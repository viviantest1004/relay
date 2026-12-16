"""Run on the inference host. Supply representative, non-private screenshots."""
import sys,statistics
import time
from engine import *
assert len(sys.argv)>1,'python3 bench.py screen1.jpg screen2.jpg ...'
for path in sys.argv[1:]:
    image=base64.b64encode(open(path,'rb').read()).decode()
    rows=[]
    for i in range(6):
        data={'model':model,'stream':True,'think':False,'options':{'temperature':0,'num_predict':128,'num_ctx':4096},
              'messages':[{'role':'user','content':f'{i}. Describe all visible controls and their exact positions in detail in Korean.','images':[image]}]}
        t=time.perf_counter()
        first=None
        with urllib.request.urlopen(urllib.request.Request('http://127.0.0.1:11434/api/chat',json.dumps(data).encode(),{'Content-Type':'application/json'}),timeout=120) as res:
            for line in res:
                obj=json.loads(line)
                if first is None and obj.get('message',{}).get('content'):first=time.perf_counter()-t
        row=(1000*first,obj['prompt_eval_duration']/1e6,obj['eval_count']*1e9/obj['eval_duration'])
        if i:rows.append(row)
        print(i,'TTFT %.0f ms | prompt %.0f ms | %.1f tokens/s'%row)
    print(model,path,'median after warmup:',list(map(statistics.median,zip(*rows))))
