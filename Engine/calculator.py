"""Bounded decimal arithmetic for spoken and typed questions. No code execution."""
import ast
from decimal import Decimal, DecimalException, localcontext
import re
import unicodedata

DIGITS={c:str(i) for i,c in enumerate('영일이삼사오육칠팔구')}
DIGITS['공']='0'
SMALL={'십':10,'백':100,'천':1000}
BIG={'만':10000,'억':100000000,'조':1000000000000}
NUM=r'(?:[0-9]+(?:[.][0-9]+)?|[.][0-9]+)'
SINO=r'[0-9영일이삼사오육칠팔구공십백천만억조]+'
COUNTS={'한':'1','하나':'1','두':'2','둘':'2','세':'3','셋':'3','네':'4','넷':'4',
        '다섯':'5','여섯':'6','일곱':'7','여덟':'8','아홉':'9','열':'10'}
COUNT='(?:'+'|'.join(COUNTS)+'|'+SINO+')'
PRIOR=r'^(?:거기에|거기서|거기다|그결과에서|그결과에|그값에서|그값에|그거에|그거|아까답에|이어서|ans|방금답에|이전결과)'


class MathError(ValueError):
    pass


def korean_number(s):
    if not s:
        raise MathError('숫자가 빠졌어요.')
    if s.isascii():return s
    if all(c in DIGITS for c in s):return ''.join(DIGITS[c] for c in s)
    total=small=0
    pending=''
    last_small=10000;last_big=10**16
    for c in s:
        if c.isdecimal() or c in DIGITS:
            pending+=DIGITS.get(c,c)
        elif c in SMALL and SMALL[c]<last_small:
            last_small=SMALL[c]
            small+=int(pending or '1')*last_small;pending=''
        elif c in BIG and BIG[c]<last_big:
            last_big=BIG[c]
            group=small+int(pending or '0')
            total+=(group if pending or small else 1)*last_big
            pending='';small=0;last_small=10000
        else:raise MathError('숫자의 단위를 다시 확인해 주세요.')
    return str(total+small+int(pending or '0'))


def _price_total(s):
    """Only accept complete price × count lists. Ignore no unparsed costs."""
    if '원' not in s or not re.search('개|장|잔|병|권|봉지|상자',s):
        return None
    s=re.sub(r'(?:[을를은는의]|합쳐서|다합쳐서|다합치면|총액|총|가격|합계|전부|모두|얼마야|얼마지|얼마인가요|얼마|얼마예요|계산해줘|계산해|알려줘|[.?!])+$','',s)
    item=re.compile(rf'({SINO})원(?:짜리|씩)?(?:[가-힣a-z]{{0,18}}?)({COUNT})(?:개|장|잔|병|권|봉지|상자)')
    parts=[]
    while s:
        m=item.match(s)
        if not m:return None
        amount,qty=m.groups()
        if re.search('원|빼|없이|제외|할인|추가|무료|빼고|대신|환불|반품',s[len(amount)+1:m.start(2)]):return None
        parts.append(korean_number(amount)+'*'+(COUNTS[qty] if qty in COUNTS else korean_number(qty)))
        s=s[m.end():]
        if s:
            join=re.match(r'(?:이랑|랑|하고|더하기|과|와|그리고|[+])',s)
            if not join or len(s)==join.end():return None
            s=s[join.end():]
    return '+'.join(parts) or None


def normalize(raw,previous=''):
    s=unicodedata.normalize('NFKC',raw).lower().strip()
    if len(s)>360:raise MathError('계산식을 조금 짧게 입력해 주세요.')
    s=re.sub(r'\s+','',s)
    if '@' in s:raise MathError('이전 결과는 “거기에”로 이어서 계산해 주세요.')
    s=s.translate(str.maketrans({'×':'*','·':'*','÷':'/','−':'-','–':'-','＋':'+','％':'%','x':'*'}))
    if ',' in s:
        s=re.sub(r'(?<![\d,])\d{1,3}(?:,\d{3})+(?![\d,])',lambda m:m[0].replace(',',''),s)
        if ',' in s:raise MathError('숫자에서 쉼표 위치를 확인해 주세요.')
    s=re.sub(r'^(?:(?:릴레이야?|계산기로|계산해줘|계산기|계산|얼마야|얼마인지|지금|좀|그럼|이거|이것도|식은|답은|:|,))+','',s)
    # Scale the complete decimal. Processing the fractional digits alone
    # would turn 2.5만원 into 2.50000원.
    def scaled(m):
        if len(m[1])>24:raise MathError('숫자가 너무 길어요.')
        value=Decimal(m[1])*Decimal({**SMALL,**BIG}[m[2]])
        return format(value.normalize(),'f')
    s=re.sub(r'(?<![\d.])(\d+\.\d+)([십백천만억조])',scaled,s)
    items=_price_total(s)
    if items:return items,True
    if '과로열고' in s and re.search('과로(?:닫고|갖고)',s) and re.search('곱하기|나누기|빼기|더하기',s):
        s=s.replace('과로열고','괄호열고').replace('과로닫고','괄호닫고').replace('과로갖고','괄호닫고')
    s=re.sub(r'([0-9영일이삼사오육칠팔구십백천만억조)])(?:계산해줘|은얼마|는얼마|은몇|는몇|은뭐|는뭐|이얼마|가얼마|얼마|몇이야|인가요|이야|이에요|알려줘|해줘|하면|=|[.?!])[^+*/%()\d-]*$',r'\1',s)
    if re.match(PRIOR,s):
        if not re.fullmatch(r'-?\d+(?:\.\d+)?',previous) or len(previous)>64:
            raise MathError('이어서 계산할 이전 결과가 없어요.')
        s=re.sub(PRIOR,f'({previous})@',s)
        s=re.sub(r'(?<=@)('+COUNT+r')배(?:해)?(?:줘|주세요)?[.?!]*$',lambda m:COUNTS.get(m[1],m[1])+'배',s)
        if re.search(r'@(?:곱해|더해|나눠|빼)(?:줘|주세요)?[.?!]*$',s):
            raise MathError('이전 결과와 계산할 숫자가 들리지 않았어요.')
    money=bool(re.search(r'[0-9영일이삼사오육칠팔구십백천만억조]원',s))
    s=re.sub(r'(?<=[0-9영일이삼사오육칠팔구십백천만억조])원','',s)
    s=s.replace('퍼센트','%').replace('프로','%')
    s=re.sub(r'(?<=의)부가세(?=.+%)|(?<=에)부가세(?=.+%)','',s)
    for word,op in [('괄호열고','('),('괄호열기','('),('괄호닫고',')'),('괄호닫기',')'),('닫는괄호',')'),('여는괄호','('),('더하기','+'),('플러스','+'),('빼기','-'),('마이너스','-'),('곱하기','*'),('곱한뒤','*'),('곱하고','*'),('나누기','/'),('나눈뒤','/'),('나누고','/'),('제곱근','sqrt'),('루트','sqrt'),('의제곱','^2'),('의세제곱','^3'),('세제곱','^3'),('제곱','^2')]:
        s=s.replace(word,op)
    s=re.sub(r'(?<=[0-9영일이삼사오육칠팔구])점(?=[0-9영일이삼사오육칠팔구])','.',s)
    s=re.sub(r'([0-9영일이삼사오육칠팔구공십백천만억조)])(?:은|는)?(?:얼마야|몇이야|뭐야|뭐지|값은|얼마지|이야|계산해줘|알려줘|예요|인가요|몇이지)[.!?]*$',r'\1',s)
    s=re.sub(r'(?:[?!。]|(?<![.])\.$|=)+$','',s)
    s=re.sub(r'(?:계산해|계산|알려|보여)?(?:줘요|주세요|줘|봐|줄래|줄수있어)$','',s)
    s=re.sub(r'(?:얼마야|얼마지|인가요|이야|일까|야|은|는|얼마|몇이지|얼마인지|계산해|계산|알려|좀|[.?!])+$','',s)
    s=re.sub('[0-9영일이삼사오육칠팔구공십백천만억조]+',lambda m:korean_number(m[0]),s)
    number=rf'(?:-?{NUM}|\(-?{NUM}\))'
    amount=re.fullmatch(rf'({number})(?:에|에서|의|@)({NUM})%(할인|할인하면|빼면|인하|차감|더하면|인상|증가|추가|더해|빼|할인가|적용)?',s)
    if amount:
        base,percent,action=amount.groups()
        if action in ('할인','할인하면','빼면','인하','차감','빼','할인가'):s=f'{base}*(1-{percent}%)'
        elif action in ('더하면','인상','증가','추가','더해'):s=f'{base}*(1+{percent}%)'
        else:s=f'{base}*{percent}%'
    else:
        command=re.fullmatch(rf'({number})(?:에서|에|과|와|랑|하고|을|를|@)({number})(?:을|를|으로|로|씩)?(더해|더한값|합쳐|빼|뺀값|곱해|곱한값|나눠|나누어|나눈값|나누면|곱하면|배)',s)
        if command:
            a,b,word=command.groups()
            op='+' if word.startswith(('더','합')) else '-' if word.startswith(('빼','뺀')) else '/' if word.startswith('나') else '*'
            s=a+op+b
        if '@' in s and not re.search(r'@(?:[+*/^−-]|sqrt)',s):
            raise MathError('이전 결과에 어떤 계산을 할지 알려 주세요.')
        s=s.replace('@','')
        s=re.sub(r'(?<=\d)(?:을|를|에|에서|과|와|랑|하고)(?=[+*/-])','',s)
        s=re.sub(r'('+NUM+r')분의('+NUM+r')',r'(\2/\1)',s)
    s=re.sub(rf'({NUM})의({NUM})배$',r'\1*\2',s)
    if s.endswith('배'):raise MathError('몇 배로 계산할지 기준 숫자도 알려 주세요.')
    s=s.replace('**','^')
    s=re.sub(r'(?<=\d)의([0-9]+)승$',r'^\1',s)
    s=re.sub(r'sqrt('+NUM+r')',r'sqrt(\1)',s)
    s=re.sub(r'(?<=\d)\(','*(',s)
    s=re.sub(r'\)(?=\d|\()',')*',s)
    if not s or not re.search(r'\d',s):
        raise MathError('계산할 식을 말씀해 주세요.')
    if s.endswith(('+','*','/','-','^')):raise MathError('마지막 숫자가 빠졌어요.')
    return s,money


def evaluate(expr):
    if len(expr)>230 or not re.fullmatch(r'(?:[0-9+*/.%^()\-]|sqrt)+',expr) or re.search(r'/[/]|[0-9]{54}|\*\*',expr):
        raise MathError('숫자와 계산 기호를 확인해 주세요.')
    expression=re.sub(r'('+NUM+r')%',r'(\1/100)',expr).replace('^','**')
    try:tree=ast.parse(expression,mode='eval')
    except (SyntaxError,ValueError,RecursionError):raise MathError('괄호와 계산 기호를 확인해 주세요.')
    if sum(1 for n in ast.walk(tree))>100:raise MathError('계산식이 너무 길어요.')
    def visit(node):
        if isinstance(node,ast.Constant) and type(node.value) in (float,int):
            return Decimal(ast.get_source_segment(expression,node))
        if isinstance(node,ast.UnaryOp) and isinstance(node.op,(ast.UAdd,ast.USub)):
            n=visit(node.operand)
            return n if isinstance(node.op,ast.UAdd) else -n
        if (isinstance(node,ast.Call) and isinstance(node.func,ast.Name) and node.func.id=='sqrt'
                and len(node.args)==1 and not node.keywords):
            n=visit(node.args[0])
            if n<0:raise MathError('음수의 제곱근은 실수로 계산할 수 없어요.')
            return n.sqrt()
        if isinstance(node,ast.BinOp):
            a,b=visit(node.left),visit(node.right)
            if isinstance(node.op,ast.Add):return a+b
            if isinstance(node.op,ast.Sub):return a-b
            if isinstance(node.op,ast.Mult):return a*b
            if isinstance(node.op,ast.Div):
                if not b:raise MathError('0으로 나눌 수 없어요.')
                return a/b
            if isinstance(node.op,ast.Pow):
                if b!=b.to_integral_value() or abs(b)>100:raise MathError('지수는 -100부터 100 사이의 정수로 입력해 주세요.')
                if a==0 and b<=0:raise MathError('이 식은 정의되지 않아요.')
                return a**int(b)
        raise MathError('지원하지 않는 계산식이에요.')
    try:
        with localcontext() as ctx:
            ctx.prec=32;ctx.Emax=70;ctx.Emin=-70
            value=visit(tree.body)
            if not value.is_finite() or abs(value)>=Decimal('1e28') or value and abs(value)<Decimal('1e-20'):
                raise MathError('결과가 표시 범위를 벗어났어요.')
            return value.normalize() if value else Decimal(0)
    except DecimalException:raise MathError('계산 가능한 숫자 범위를 벗어났어요.')


def result(expr,money=False):
    number=evaluate(expr)
    raw=format(number,'f')
    places=0 if number==number.to_integral_value() else min(22,max(10,4-number.adjusted()))
    display=format(number, f',.{places}f')
    if '.' in display:display=display.rstrip('0').rstrip('.')
    operator=' ≈ ' if Decimal(display.replace(',',''))!=number else ' = '
    label=expr.replace('*',' × ').replace('/',' ÷ ').replace('+',' + ').replace('sqrt','√')
    label=re.sub(r'(?<=[0-9)%])-', ' − ',label)
    label=re.sub(r'(?<![.\d])\d{4,}(?![.\d])',lambda m:format(int(m[0]),','),label)
    total=display+('원' if money else '')
    note=(label+operator+total) if len(label+total)<75 else total
    return {'action':'done','note':note,'text':raw}


def direct(task,previous='',previous_unit=''):
    expr,money=normalize(task,previous)
    carried=previous_unit=='원' and expr.startswith('('+previous+')') and not expr.startswith('('+previous+')^')
    return result(expr,money or carried)


def screen_order(raw):
    """Separate user-specified quantities from visible unit prices."""
    s=unicodedata.normalize('NFKC',raw).strip()
    if len(s)>300:return []
    s=re.sub(r'\s+','',s)
    if not re.search('합계|합쳐|얼마|계산|총액|더해|다합',s):return []
    if re.search('할인|부가세|퍼센트|포함|제외|빼|원|%|나눠',s):return []
    s=re.sub(r'^(?:이화면에서|화면에서|화면에있는|화면에나온|화면에보이는|화면속|보이는|여기있는|이표에서|메뉴판에서|여기서|사진속|지금보이는|목록에서|가격표에서)+','',s)
    s=re.sub(r'(?:얼마예요|얼마야|얼마지|얼마인가요|계산해줘|계산|알려줘|더해줘|합계|다합치면|합쳐서|합쳐|총액|가격|총|모두|다|이면|면|은|는|을|를|의|[.?!])+$','',s)
    unit=r'(?:개|잔|병|권|봉지|상자|장|인분|팩|판|그릇|벌)'
    item=re.compile(r'([가-힣a-zA-Z]{1,18}?)(?:을|를)?(?:('+COUNT+r')'+unit+r'|(하나|둘|셋|넷|다섯|여섯|일곱|여덟|아홉|열))')
    rows=[]
    while s:
        m=item.match(s)
        if not m:return []
        name,n,plain=m.groups()
        q=n or plain
        count=int(COUNTS[q] if q in COUNTS else korean_number(q))
        if not 1<=count<=9999:raise MathError('수량을 다시 확인해 주세요.')
        rows.append((name,count))
        s=s[m.end():]
        if not s:break
        link=re.match(r'(?:그리고|이랑|랑|와|과|하고|,|[+])',s)
        if not link or len(s)==link.end():return []
        s=s[link.end():]
    return rows if 1<=len(rows)<=6 else []


def order_result(rows,prices):
    if not isinstance(prices,dict) or set(prices)!={n for n,k in rows} or any(
        type(value) is not int or not 0<value<=10**12 for value in prices.values()):
        raise MathError('단가가 분명하게 보이지 않아요.')
    expr='+'.join(str(prices[n])+('*'+str(k) if k!=1 else '') for n,k in rows)
    return result(expr,True)
