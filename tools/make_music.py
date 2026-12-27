"""MY RADIO のオリジナル音楽を合成する（外部素材は不使用）。
使い方: python3 tools/make_music.py   → MyRadio/Resources/Music/*.wav"""
import wave, pathlib
import numpy as np
SR=22050
OUT=pathlib.Path(__file__).resolve().parent.parent/'MyRadio/Resources/Music'
rng=np.random.default_rng(7)
f=lambda m:440*2**((m-69)/12)
def ep(m,d,v):            # やわらかい電子ピアノ
    t=np.arange(int((d+1.4)*SR))/SR; w=2*np.pi*f(m)*t
    s=np.sin(w+0.9*np.exp(-t*3.5)*np.sin(w))+.22*np.sin(2*w)*np.exp(-t*4)
    e=np.minimum(t/.012,1)*np.exp(-t*1.1); e*=np.where(t>d,np.exp(-(t-d)*5),1)
    return s*e*v*(1+.07*np.sin(2*np.pi*4.5*t))
def bell(m,d,v):
    t=np.arange(int((d+1.6)*SR))/SR; w=2*np.pi*f(m)*t
    return v*np.minimum(t/.004,1)*(np.sin(w)*np.exp(-t*2.4)+.3*np.sin(3.01*w)*np.exp(-t*7))
def bass(m,d,v):
    t=np.arange(int((d+.2)*SR))/SR; w=2*np.pi*f(m)*t
    return v*np.minimum(t/.015,1)*np.exp(-t*1.3)*np.where(t>d,np.exp(-(t-d)*25),1)*(np.sin(w)+.35*np.sin(2*w)+.12*np.sin(3*w))
def brush(v):
    n=int(.16*SR); x=np.diff(rng.standard_normal(n+1)); return v*x*np.exp(-np.arange(n)/SR*30)
def put(buf,at,s,loop=False):
    i=int(at*SR)
    if loop: np.add.at(buf,(i+np.arange(len(s)))%len(buf),s)
    else:
        n=min(len(s),len(buf)-i); buf[i:i+n]+=s[:n]
def save(name,x,peak):
    x=x/np.abs(x).max()*peak
    with wave.open(str(OUT/name),'wb') as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(SR); w.writeframes((x*32767).astype('<i2').tobytes())
    print(name,round(len(x)/SR,2),'s rms',round(20*np.log10(np.sqrt((x**2).mean())),1),'dB')
def tail(x,sec):
    n=int(sec*SR); x[-n:]*=np.linspace(1,0,n)**2; return x
# 背景音楽: 76拍/分 16小節のくり返し
b=60/76; bar=4*b
P=[(41,[57,60,64,67]),(40,[55,59,62,67]),(38,[53,57,60,64]),(43,[53,57,59,64]),
   (36,[55,59,62,64]),(45,[55,60,64,67]),(38,[53,57,60,65]),(43,[53,57,60,62])]
M={0:[(1.5,76),(2,79),(3,74)],2:[(1,72),(2.5,69)],4:[(1.5,74),(2,76),(3.5,79)],7:[(1,74),(2,71)],
   8:[(1.5,79),(2.5,81)],10:[(1,76),(2,72),(3,69)],12:[(2,76)],14:[(1,77),(2.5,74)]}
x=np.zeros(int(16*bar*SR))
for k in range(16):
    r,c=P[k%8]; t=k*bar
    for j,n in enumerate(c):
        put(x,t+j*.018,ep(n,1.7*b,.16),1); put(x,t+2.5*b+j*.012,ep(n,1.1*b,.10),1)
    put(x,t,bass(r,1.6*b,.26),1); put(x,t+2*b,bass(r+7 if k%2 else r,1.3*b,.18),1)
    for q in (1,3): put(x,t+q*b,brush(.02),1)
    for q in range(4): put(x,t+(q+.66)*b,brush(.008),1)
    for q,n in M.get(k,[]): put(x,t+q*b,bell(n,b,.045),1)
save('radio_bgm.wav',x,.5)
# 始まりの曲
b=60/112; x=np.zeros(int(6.2*SR))
for at,r,c in [(0,41,[60,64,67,72]),(1.5,43,[59,62,65,71]),(3,36,[60,64,67,74]),(4.5,36,[60,64,67,76])]:
    for j,n in enumerate(c): put(x,at*b+j*.02,ep(n,1.2*b,.2))
    put(x,at*b,bass(r,1.1*b,.3))
for q,n in [(0,72),(.5,76),(1,79),(1.5,83),(2,81),(2.5,79),(3,84),(4.5,88)]: put(x,q*b,bell(n,b,.2))
for q in range(1,6): put(x,q*b,brush(.04))
save('radio_opening.wav',tail(x,2.2),.7)
# 話題の切り替え音
x=np.zeros(int(2.0*SR))
for i,n in enumerate([79,84,88]): put(x,i*.13,bell(n,.5,.2)); put(x,i*.13,ep(n-12,.3,.1))
save('radio_change.wav',tail(x,.8),.5)
# 終わりの曲
b=60/84; x=np.zeros(int(6.5*SR))
for at,r,c in [(0,41,[57,60,64,67]),(1.5,43,[57,59,65,67]),(3,36,[55,60,64,71])]:
    for j,n in enumerate(c): put(x,at*b+j*.03,ep(n,(3 if at==3 else 1.3)*b,.2))
    put(x,at*b,bass(r,1.3*b,.28))
for q,n in [(0,76),(.5,79),(1.5,77),(2,74),(3,72),(3.5,79),(4,84)]: put(x,q*b,bell(n,b,.15))
save('radio_ending.wav',tail(x,2.5),.6)

# ツッコミの太鼓（ドン・ドン・シャン）
def drum(m0,d,v):
    t=np.arange(int(d*SR))/SR; return v*np.sin(2*np.pi*(f(m0)*t+14*(1-np.exp(-t*18))/18*3))*np.exp(-t*14)
def cymbal(v):
    n=int(.6*SR); return v*np.diff(np.diff(rng.standard_normal(n+2)))*np.exp(-np.arange(n)/SR*8)
x=np.zeros(int(1.0*SR)); put(x,0,drum(50,.3,.6)); put(x,.13,drum(45,.3,.6)); put(x,.30,cymbal(.10))
save('radio_rim.wav',tail(x,.2),.5)
# クイズの出題音と正解音
x=np.zeros(int(1.4*SR))
for i,n in enumerate([67,72,76,79]): put(x,i*.09,bell(n,.4,.2))
put(x,.42,bell(84,.6,.25)); save('radio_quiz.wav',tail(x,.6),.5)
x=np.zeros(int(1.2*SR))
for q,n in [(0,88),(.16,84),(.36,88),(.52,84)]: put(x,q,bell(n,.4,.22))
save('radio_correct.wav',tail(x,.5),.5)
