"""One resident MLX vision model on the inference host, with a serial GPU worker."""
from concurrent.futures import ThreadPoolExecutor
from functools import lru_cache
import base64
import io
import json
import os
from pathlib import Path
import re
import sys

NAME = 'LiquidAI/LFM2.5-VL-3B-MLX-4bit'
ROOT = Path(os.getenv('RELAY_LFM', str(Path(__file__).resolve().parent/'lfm-mlx-4bit')))
worker = ThreadPoolExecutor(max_workers=1, thread_name_prefix='relay-vision')
ready = False


@lru_cache(maxsize=1)
def _load():
    cfg = json.loads((ROOT / 'config.json').read_text())
    quant = cfg.get('quantization', {})
    if (cfg.get('model_type') != 'lfm2_vl' or quant.get('bits') != 4 or
            quant.get('group_size') != 64 or (ROOT/'model.safetensors').stat().st_size != 2370251601):
        raise ValueError('LFM checkpoint mismatch')
    os.environ['HF_HUB_OFFLINE'] = '1'
    os.environ['HF_HUB_DISABLE_TELEMETRY'] = '1'
    os.environ['TOKENIZERS_PARALLELISM'] = 'false'
    from mlx_vlm import load
    return load(str(ROOT), trust_remote_code=False)


def _image(payload):
    from PIL import Image
    blob = base64.b64decode(payload, validate=True)
    with Image.open(io.BytesIO(blob)) as img:
        if img.width * img.height > 16000000 or img.format not in ('JPEG','PNG'):
            raise ValueError('unsupported screen image')
        return img.convert('RGB')


def _tokens(prompt, cancelled):
    if cancelled():
        raise BrokenPipeError()
    model, proc = _load()
    from mlx_vlm import apply_chat_template, stream_generate
    from mlx_vlm.structured import build_json_schema_logits_processor
    images = []
    messages = []
    for m in prompt['messages']:
        if m.get('images'):
            if images or len(m['images']) != 1:
                raise ValueError('one image per frame')
            images = [_image(m['images'][0])]
            messages.append({'role':m['role'],'content':[{'type':'image'}, {'type':'text','text':m['content']}]})
        else:
            messages.append({'role':m['role'],'content':m['content']})
    template = apply_chat_template(proc, model.config, messages,
                                   add_generation_prompt=True, num_images=len(images))
    opts = dict(temperature=0.0, max_tokens=prompt['options']['num_predict'])
    if 'format' in prompt:
        opts['logits_processors']=[build_json_schema_logits_processor(proc.tokenizer,prompt['format'])]
    sequence=stream_generate(model, proc, template, image=images or None, **opts)
    try:
        for token in sequence:
            if cancelled():
                raise BrokenPipeError()
            if token.text:
                yield token.text
    finally:
        sequence.close()


def _events(prompt, cancelled):
    for chunk in _tokens(prompt,cancelled):
        yield json.dumps({'message':{'content':chunk}})
    yield '{"done":true}'


def _warm():
    global ready
    _load()
    # Warm the image encoder too, without reading any real screen on startup.
    from PIL import Image
    buf=io.BytesIO()
    Image.new('RGB',(512,320),(45,48,51)).save(buf,format='PNG')
    list(_tokens({'messages':[{'role':'user','images':[base64.b64encode(buf.getvalue()).decode()],
                               'content':'Name the background color.'}],
                  'options':{'num_predict':3}}, lambda:False))
    ready=True


def prepare():
    worker.submit(_warm).result(timeout=75)


def _box(text):
    """Accept exactly one well-formed, non-degenerate control rectangle."""
    try:
        parsed=json.loads(text.strip())
    except (ValueError,TypeError):
        return None
    if isinstance(parsed,list) and len(parsed)==1:
        parsed=parsed[0]
    if isinstance(parsed,dict):
        parsed=parsed.get('bbox_2d',parsed.get('bbox'))
    if not isinstance(parsed,list) or len(parsed)!=4 or not all(type(n) is int and 0<=n<=1000 for n in parsed):
        return None
    x,y,r,b=parsed
    if not (3<=r-x<=830 and 3<=b-y<=630 and (r-x)*(b-y)<290000):
        return None
    return x,y,r,b


def box_center(text):
    rect=_box(text)
    if not rect:return None
    x,y,r,b=rect
    return (x+r)//2,(y+b)//2


def _verify_label(name,region,cancelled):
    # Do not give the requested name to the verification pass. Read the
    # isolated control without the rest of the screen or the previous prompt.
    buf=io.BytesIO()
    region.save(buf,format='PNG')
    prompt={'messages':[{'role':'user','images':[base64.b64encode(buf.getvalue()).decode()],
                         'content':'Transcribe the entire label visible on this button. Only the exact text. If unlabeled return NONE.'}],
            'options':{'num_predict':28}}
    actual=''.join(_tokens(prompt,cancelled))
    clean=lambda x:re.sub(r'[\W_]+','',x.casefold())
    expected=re.sub(r'(?:버튼|button)$','',clean(name))
    return bool(expected) and clean(actual)==expected


_HUES={'빨간':0,'빨강':0,'붉은':0,'노란':43,'노랑':43,'초록':85,'녹색':85,
       '파란':157,'파랑':157,'보라':202,'주황':20}


def _hue(name):
    return next((v for k,v in _HUES.items() if k in name),None)


def _colored_pixels(im,hue):
    pixels=im.convert('HSV').tobytes()
    return (s>75 and v>75 and min(abs(h-hue),256-abs(h-hue))<23
            for h,s,v in zip(pixels[::3],pixels[1::3],pixels[2::3]))


def _color_matches(name,region):
    hue=_hue(name)
    return hue is None or sum(_colored_pixels(region.resize((28,28)),hue))>=25


def _color_choices(full,hue):
    """Find substantial solid-color controls, excluding thin rules and glyphs."""
    w=min(full.width,320)
    h=max(1,round(full.height*w/full.width))
    mask=bytearray(_colored_pixels(full.resize((w,h)),hue))
    results=[]
    for i in range(len(mask)):
        if not mask[i]:continue
        mask[i]=0
        left=right=i%w;top=bottom=i//w
        pending=[i];n=0
        while pending:
            k=pending.pop();x=k%w;y=k//w;n+=1
            left=min(left,x);right=max(right,x);top=min(top,y);bottom=max(bottom,y)
            for j in (k-w,k+w,k-1 if x else -1,k+1 if x+1<w else -1):
                if 0<=j<len(mask) and mask[j]:
                    mask[j]=0;pending.append(j)
        width=right+1-left;height=bottom+1-top
        if (width>=7 and height>=4 and n>=max(28,w*h*0.0005)
                and 0.55<=width/height<=10 and n>=0.54*width*height
                and width*height<0.29*w*h):
            results.append((left*1000/w,top*1000/h,(right+1)*1000/w,(bottom+1)*1000/h))
    # Letter counters can enclose a small island of the button background.
    return [a for a in results if not any(
        b[0]<=a[0] and b[1]<=a[1] and a[2]<=b[2] and a[3]<=b[3] and a!=b
        for b in results)]


def _color_constraint(label,task,image):
    # This can veto a model choice, never authorize an input on its own.
    hue=_hue(label)
    simple=re.sub(r'왼쪽|오른쪽|좌측|우측|위쪽|아래쪽|상단|하단|에있는|화면|\s','',label)
    if hue is None or not re.fullmatch(r'(?:'+'|'.join(_HUES)+r')(?:색|색깔)?(?:버튼|상자|블록|도형)?',simple):
        return None
    choices=_color_choices(_image(image),hue)
    if len(choices)<2:return None
    if re.search('왼쪽|좌측',task):choices=[r for r in choices if r[0]+r[2]<1000]
    if re.search('오른쪽|우측',task):choices=[r for r in choices if r[0]+r[2]>1000]
    if re.search('위쪽|상단',task):choices=[r for r in choices if r[1]+r[3]<1000]
    if re.search('아래쪽|하단',task):choices=[r for r in choices if r[1]+r[3]>1000]
    return choices[0] if len(choices)==1 else False


def _locate(label, image, cancelled):
    if not isinstance(label,str) or not 1<=len(label)<=100 or any(x in label.lower() for x in
        ('captcha','결제','구매','인증','암호','비밀번호','허용','삭제','전송','로그인','게시','승인','보내기','제출','공유','비밀키')):
        return None
    if re.sub(r'\s+', '', label) in ('여기','거기','이거','저거','그거','이것','저것'):
        return None
    description=label.strip()
    kind='control' if re.search('아이콘|메뉴|화살표|모양|슬라이더|창|상자|도형|블록|항목|사진|icon|folder|panel|input',description,re.I) else 'button'
    q=('Detect the '+kind+' '+json.dumps(description,ensure_ascii=False)+
       '. Output only a JSON list of bounding boxes [xmin,ymin,xmax,ymax] in [0,1000].')
    prompt={'messages':[{'role':'user','content':q,'images':[image]}],'options':{'num_predict':86}}
    result=''.join(_tokens(prompt,cancelled))
    box=_box(result)
    if not box:return None
    full=_image(image)
    region=full.crop(tuple(round(k*(full.width if i%2==0 else full.height)/1000) for i,k in enumerate(box)))
    if min(region.size)<3 or not _color_matches(description,region):
        return None
    visual=re.search('모양|색|화살표|아이콘|파란|검은|흰|하얀|빨간|노란|초록|보라|주황|번째|위쪽|아래쪽|가운데|좌측|우측|왼쪽|오른쪽|파랑|빨강|점세개|톱니|그림|마크|입력|검색창|슬라이더|조절점|핸들|손잡이|상자|막대|도형|모서리|icon|arrow',description,re.I)
    if not visual and not _verify_label(description,region,cancelled):return None
    return box_center(result)


def _spatial(d, cancelled):
    spec=d.get('targets')
    if not isinstance(spec,list) or len(spec) not in (1,2):
        return None
    op=d.get('gesture')
    if op not in ('point','click','hover','right','double','hold','middle','drag','scroll','hscroll'):
        return None
    if len(spec) != (2 if op=='drag' else 1):
        return {'action':'ask','note':'시작과 끝을 모두 알려 주세요.'}
    coords=[]
    for name in spec:
        if not isinstance(name,str):return {'action':'ask','note':'대상 이름을 확인해 주세요.'}
        task=d.get('task','') if len(spec)==1 else name
        constraint=_color_constraint(name,task,d['image'])
        if constraint is False:
            return {'action':'ask','note':'같은 색이 여러 곳에 있어요. 방향이나 이름을 알려 주세요.'}
        query=name
        if constraint is not None:
            side=next((x for x in ['왼쪽','오른쪽','좌측','우측','위쪽','아래쪽','상단','하단'] if x in task),'')
            if side and side not in name:query=side+' '+name
        p=_locate(query,d['image'],cancelled)
        if p and constraint is not None:
            x,y,r,b=constraint
            if not (x<=p[0]<=r and y<=p[1]<=b):p=None
        if not p:
            return {'action':'ask','note':'화면에서 대상을 정확히 구분하지 못했어요.'}
        coords.append(p)
    result={'action':op,'note':'여기예요.' if op=='point' else '위치 확인','x':coords[0][0],'y':coords[0][1]}
    if op=='drag':
        result.update(x2=coords[1][0],y2=coords[1][1])
    if op in ('scroll','hscroll'):
        result['steps']=d.get('steps',-3)
    return result


def infer(d,prompt,reader,preview,cancelled):
    def generate():
        if d.get('mode','act')=='act' and d.get('targets') and not d.get('history'):
            located=_spatial(d,cancelled)
            if located is not None:return located
        if cancelled():raise BrokenPipeError()
        stream=_events(prompt,cancelled)
        try:
            return reader(stream,preview)
        finally:
            stream.close()
    return worker.submit(generate).result(timeout=62)
