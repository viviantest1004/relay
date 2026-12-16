"""Offline speech recognition. All MLX calls share one thread and one Nano."""
import base64
from concurrent.futures import ThreadPoolExecutor
from functools import lru_cache
import io
import json
import os
from pathlib import Path
import re
import sys
import wave

NAME = 'Cohere Transcribe 2.0 Nano · 450M MLX BF16'
os.environ.setdefault('HF_HUB_OFFLINE', '1')
os.environ.setdefault('TOKENIZERS_PARALLELISM', 'false')
root = Path(__file__).resolve().parent
if root.name == 'Engine':
    root = root.parent
NANO = Path(os.getenv('RELAY_NANO', str(root / 'nano-bf16')))
worker = ThreadPoolExecutor(max_workers=1, thread_name_prefix='relay-nano')
ready = False


@lru_cache(maxsize=1)
def _load():
    path = NANO / 'model'
    config = json.loads((path / 'config.json').read_text())
    if (config.get('model_type') != 'cohere_asr_v2' or
            config.get('quantization') or config.get('quantization_config') or
            config.get('dtype') != 'bfloat16' or
            (path / 'model.safetensors').stat().st_size != 938978199):
        raise ValueError('Unexpected Nano model')
    sys.path.insert(0, str(NANO / 'runtime'))
    from mlx_audio.stt import load
    return load(str(path))


LANGUAGES = ('ar','de','el','en','es','fr','it','ja','ko','nl','pl','pt','vi','zh','auto')


def _decode(samples, short_retry=False, language='ko'):
    import mlx.core as mx
    import numpy as np
    from scipy.signal import resample_poly
    model = _load()
    # Keep a short boundary at both ends. The end pad is synthetic, never a wait.
    buf = np.pad(samples, (0,1600) if short_retry else (800,7200))
    if not short_retry and len(samples) <= 56000:
        buf = resample_poly(buf, 26, 25)
    mx.random.seed(7)
    result = model.generate(buf, sample_rate=16000, language=language,
                            transcript_mode='verbatim', word_timestamps=False,
                            max_tokens=min(256, 24 + len(samples) // 950))
    return result.text.strip()


def prepare():
    global ready
    import numpy as np
    worker.submit(_decode, np.zeros(16000, dtype=np.float32)).result(timeout=35)
    ready = True


def normalize(text):
    text = re.sub(r'(열어|눌러|보여|해|찾아|알려|켜|꺼)\s*(?:죠|주어)(?=[.!? ]*$)', r'\1 줘', text.strip())
    return re.sub(r'멈추어(?=[.!? ]*$)', '멈춰', text)

def _word_scores(samples, phrases):
    """Score fixed token sequences against one Nano encoder output, in nats."""
    import mlx.core as mx
    import numpy as np
    from scipy.signal import resample_poly
    m = _load()
    audio = resample_poly(np.pad(samples, (800,7200)), 26, 25)
    signal = m._frontend._normalize_waveform(mx.array(audio, dtype=mx.float32))
    feats, lengths = m._frontend([signal])
    dtype = m.model['encoder'].subsampler.layers[0].weight.dtype
    encoded, valid, _ = m.encode(feats.astype(dtype), lengths, timestamps=False)
    memory = m.model['decoder'].proj(encoded)
    prompt = m.prompt_tokens('ko', 'verbatim')
    def score(text):
        ids = m._tokenizer.encode(text, add_special_tokens=False).ids
        output = m.decode(mx.array([prompt+ids[:-1]]), memory, valid, m.make_cache())
        logits = output[0,len(prompt)-1:].astype(mx.float32)
        lp = logits - mx.logsumexp(logits, axis=-1, keepdims=True)
        return float(mx.sum(mx.take_along_axis(lp, mx.array(ids)[:,None], axis=-1)).item())
    return [score(text) for text in phrases]


def _app_name(samples, primary):
    """Contextual bias only for a complete, standalone app-open utterance.

    '그럼' is a single token, but '크롬' needs four. Require acoustic support
    on both the full request and an independent truncated decode. Never turn
    a partial name, a negative, a longer conversation or a quotation into input.
    """
    import numpy as np
    if not 6400 <= len(samples) <= 50560:return None
    short=re.sub(r'\s+', '', primary).rstrip('.!?')
    hit=re.fullmatch(r'(그럼|구글그룹)(열어|실행해|띄워|켜)(줘|주세요|줘요|봐|줄래)?',short)
    if not hit:return None
    original,verb,suffix=hit.groups()
    chrome='크롬' if original=='그럼' else '구글 크롬'
    rival='그럼' if original=='그럼' else '구글 그룹'
    ending=' '+verb+(suffix or '')
    # No audio leaves the selected engine and none is cached.
    try:
        app,other=_word_scores(samples,[chrome+ending,rival+ending])
        margin=3.0 if original=='구글그룹' else (9.25 if suffix=='줘' else 5.25)
        if app < -11 or app-other < -margin:return None
        voiced=np.flatnonzero(np.abs(samples)>0.06*np.max(np.abs(samples)))
        if len(voiced)<500 or voiced[-1]-voiced[0]<4000:return None
        edge=int(voiced[0]+(voiced[-1]-voiced[0])*0.85)
        a,b=_word_scores(samples[:edge],[chrome,rival])
        if a-b>=-5.5 and a>=-9:
            return chrome+ending
        if original=='그럼' and suffix=='줘' and a-b>=-8:
            # Some speakers connect the polite ending to the last syllable.
            # Require an additional crop that supports the same name.
            edge=int(voiced[0]+(voiced[-1]-voiced[0])*0.9)
            a,b=_word_scores(samples[:edge],[chrome,rival])
            if a-b>=-5 and a>=-8:return chrome+ending
    except (AttributeError,IndexError,KeyError,TypeError,ValueError,RuntimeError):
        # A different compatible runtime can still use normal transcription.
        pass
    return None


def _recognize(samples, language='ko'):
    """Use the same Nano at a slower rate only for ambiguous short speech."""
    from scipy.signal import resample_poly
    if language != 'ko':
        # The repairs below are for Korean sounds. Other languages are taken as transcribed.
        return _decode(samples, language=language).strip()
    primary=normalize(_decode(samples))
    if len(samples)>56000:return primary
    compact=lambda s:re.sub(r'[\s.!?,]','',s)
    def again(speed):
        audio=resample_poly(samples,speed,100)
        return normalize(_decode(audio))
    s=compact(primary)
    app = _app_name(samples, primary)
    if app:return app
    # If a very short Korean utterance was decoded as mixed scripts, try
    # the untouched rate. Only a non-action reply or pause can be recovered.
    if len(samples)<=36000 and (not s or re.search(r'[^\u0000-\u007f가-힣ㄱ-ㅎㅏ-ㅣ]',s)
                               or re.fullmatch(r'안녕(?:딜레이|딜리|미래)|릴리멈춰|릴리안녕',s)):
        candidate=normalize(_decode(samples,short_retry=True))
        if re.fullmatch(r'(?:(?:릴레이|릴레이야)?안녕(?:하세요)?(?:릴레이)?|내말들려|잘들려|릴레이|릴레이멈춰|마이크(?:꺼줘|일시정지))',compact(candidate)):
            return candidate
    if re.fullmatch(r'(?:새채팅|새대화)불러(?:줘|주어)',s):
        # Never substitute a command just because a word sounds similar.
        # Require agreement between two independent rates and the same target.
        expected=s[:s.index('불러')]+'눌러줘'
        a=again(112)
        if compact(a)==expected and compact(again(124))==expected:return a
    elif re.fullmatch(r'거기(?:에|서)(?:더해|빼|곱해|나눠)줘',s):
        alt=again(130)
        if re.fullmatch(r'거기(?:에|서)[0-9영일이삼사오육칠팔구십백천만.]+(?:더해|빼|곱해|나눠)줘',compact(alt)) and compact(alt).endswith(s[3:]):
            return alt
    elif s.endswith('나누기형'):
        alt=again(106)
        if compact(alt)==s[:-1]+'영':return alt
    return primary


def transcribe(d):
    global ready
    import numpy as np
    blob = base64.b64decode(d['audio'], validate=True)
    with wave.open(io.BytesIO(blob), 'rb') as w:
        if (w.getnchannels(), w.getsampwidth(), w.getframerate()) != (1, 2, 16000) or w.getnframes() > 61 * 16000:
            raise ValueError('16 kHz 모노 음성이 필요합니다')
        raw = w.readframes(w.getnframes())
    samples = np.frombuffer(raw, dtype='<i2').astype(np.float32) / 32768
    retry = {'action': 'ask', 'note': '음성 대기'}
    if len(samples) < 3200 or np.max(np.abs(samples)) < 0.004:
        return retry
    # Stationary noise without voiced changes should not reach a command parser.
    frames = samples[:len(samples) // 320 * 320].reshape(-1, 320)
    rms = np.sqrt(np.mean(frames * frames, axis=1))
    if np.max(rms) < 0.001 or np.percentile(rms, 95) < 1.45 * np.percentile(rms, 15):
        return retry
    samples *= min(8.0, 0.90 / np.max(np.abs(samples)))
    language = d.get('lang') if d.get('lang') in LANGUAGES else 'ko'
    text = worker.submit(_recognize, samples, language).result(timeout=25)
    ready = True
    if (not 1 <= len(text) <= 800 or re.search(r'(.{4,})\1{3}', text) or
        text.strip(' .!') in ('시청해 주셔서 감사합니다', '시청해주셔서 감사합니다', '구독과 좋아요', '자막 제공')):
        return retry
    return {'action': 'transcript', 'note': text}


if __name__ == '__main__':
    prepare()
    print('음성 모델 준비 완료', NAME)
