"""Run without model loading, screenshots, audio devices or input events."""
import json
from pathlib import Path
import sys
import unittest
from unittest.mock import patch

sys.dont_write_bytecode=True
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'Engine'))
import calculator as calc
import engine
import speech
import vision
import protocol

class Arithmetic(unittest.TestCase):
    def test_arithmetic(self):
        values={
            '12,500원의 15%':'1875','12500원의 15%는 얼마야?':'1875',
            '12,500원에서 15% 할인하면 얼마야?':'10625',
            '괄호 열고 8 더하기 4 괄호 닫고 곱하기 3':'36',
            '3.5 * (2 + 4)':'21','팔 곱하기 칠은 얼마야':'56','삼 더하기 사는 얼마야':'7',
            '2만 5천 원의 10퍼센트':'2500','일만 이천오백 원의 십오 퍼센트':'1875',
            '0.1+0.2':'0.3','0.1 더하기 0.2.':'0.3','제곱근 16':'4','2^10':'1024',
            '1+2=?':'3','7 곱하기 8은?':'56','0.2의 5%':'0.01',
            '200*15%':'30','5%':'0.05','25 더하기 17 계산해 줘':'42',
            '2의 제곱':'4','12000을 3으로 나눠줘':'4000','3의 2배':'6',
            '2.5만 원의 10%':'2500','마이너스 사 곱하기 오':'-20',
            '5만 원의 부가세 10% 더해줘.':'55000','루트 십육은 얼마야':'4',
            '25,000원짜리 셔츠 2개랑 15,000원짜리 바지 3개의 총액은 얼마야?':'95000',
            '천이백 원짜리 사과 세 개랑 오백 원짜리 배 두 개는 합쳐서 얼마야?':'4600',
            '1200원짜리 사과 세 개랑 500원짜리 배 두 개는 합쳐서 얼마야?':'4600',
        }
        with patch.object(engine,'complete',side_effect=AssertionError('unexpected model request')):
            for text,expected in values.items():
                with self.subTest(text=text):
                    r=engine.infer(dict(task=text,mode='calculate'))
                    self.assertEqual((r['action'],r['text']),('done',expected))
        self.assertTrue(calc.direct('3분의 1 더하기 4분의 1')['text'].startswith('0.583333'))
        self.assertIn('≈',calc.direct('100 나누기 3')['note'])

    def test_previous(self):
        self.assertEqual(calc.direct('거기서 2 빼 줘','36')['text'],'34')
        for s in ['거기에 2 곱해','거기에이 곱해줘.','거기에 두 배 해 줘']:
            self.assertEqual(calc.direct(s,'1875','원')['note'],'(1,875) × 2 = 3,750원')
        self.assertTrue(calc.direct('거기에 2 곱해',calc.direct('1/3')['text'])['text'].startswith('0.666666'))
        for s,prev in [('거기에 2','36'), ('거기에 곱해줘','36'), ('거기에 2 곱해',''), ('거기에 2 곱해','1+1')]:
            with self.assertRaises(calc.MathError):calc.direct(s,prev)

    def test_limits(self):
        for expr in ('1/0','2^101','sqrt(-9)','2^3.5','2**10','0^0','0^-1','sqrt()','2//1','().__class__','True','9'*240,'1+'*70+'1','123456789012345678901234567890','x()', 'abs(2)'):
            with self.subTest(expr=expr),self.assertRaises(calc.MathError):calc.evaluate(expr)
        for task in ['100 나누기 0','12,34원 + 10원','1+','2^^3','1/0','9^999','거기에 5 더해 줘']:
            with patch.object(engine,'complete',side_effect=AssertionError('unexpected model request')):
                self.assertEqual(engine.infer(dict(task=task,mode='calculate'))['action'],'ask')

    def test_unit_prices(self):
        for question in ['보이는 커피 2잔이랑 빵 하나는 총 얼마야?','화면에 보이는 커피 두 잔이랑 빵 한 개는 얼마야?']:
            rows=calc.screen_order(question)
            self.assertEqual(rows,[('커피',2),('빵',1)])
            with patch.object(engine,'complete',return_value={'커피':3900,'빵':4200}):
                r=engine.infer(dict(task=question,image='fixture',mode='calculate'))
                self.assertEqual(r['note'],'3,900 × 2 + 4,200 = 12,000원')
            for prices in [{'커피':3900},{'커피':3900,'빵':0},{'커피':True,'빵':42},{'action':'click'}]:
                with self.assertRaises(calc.MathError):calc.order_result(rows,prices)

    def test_model_proposal_is_only_arithmetic(self):
        payload=dict(task='첫째 날 12쪽 둘째 날 9쪽 읽었으면 총 몇 쪽이야?',mode='calculate')
        for proposal in [{'action':'click'},{'expression':'12+900'},{'expression':'12+9+9'},{'expression':'12 + 9 + 1'},{'expression':'12+9+exec(12)'}]:
            with patch.object(engine,'complete',return_value=proposal):
                self.assertEqual(engine.infer(payload)['action'],'ask')
        with patch.object(engine,'complete',return_value={'expression':'12 + 9'}):
            self.assertEqual(engine.infer(payload)['text'],'21')

class Output(unittest.TestCase):
    def test_box(self):
        self.assertEqual(vision.box_center('[[100,150,260,300]]'),(180,225))
        for entry in [[[100,120,150,250],[200,300,250,400]], [], [0,0,1000,1000],
                      [1,2,1,10],[-10,32,126,60],[True,0,50,60],[20,20,30,1001]]:
            self.assertIsNone(vision.box_center(json.dumps(entry)))

    def test_gestures(self):
        for action in ['scroll','hscroll']:
            for steps in [0,9,-9,True]:
                with self.assertRaises(ValueError):protocol.validate(dict(action=action,note='이동',x=121,y=98,steps=steps))
        with self.assertRaises(ValueError):
            protocol.validate(dict(action='drag',x=10,y=12,x2=10,y2=12,note='드래그'))
        self.assertNotEqual(protocol.guard(dict(action='click',x=1,y=3,note=''), '누르지 말고 위치만 표시해 줘')['action'],'click')

    def test_voice_and_answer(self):
        self.assertEqual(speech.normalize('눌러 주어.'),'눌러 줘.')
        self.assertIn('BF16',speech.NAME)
        self.assertNotIn('4-bit',speech.NAME)
        raw=[json.dumps({'message':{'content':s}}) for s in ('안','녕','하세요.')]
        previews=[]
        out=engine.read_answer(raw+['{"done":true}'],previews.append)
        self.assertEqual(out,{'action':'done','note':'안녕하세요.'})
        self.assertEqual(previews,['안','안녕','안녕하세요.'])

if __name__=='__main__':unittest.main()
