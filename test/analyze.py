import sys, numpy as np, soundfile as sf
x, sr = sf.read(sys.argv[1])
print(sr, x.shape, 'nan', np.isnan(x).any(), 'peak', np.abs(x).max().round(3))
def freqs(ch, w=0.1):
    out=[]; n=int(w*sr)
    for i in range(0, len(ch)-n, n):
        seg=ch[i:i+n]; zc=np.where((seg[:-1]<0)&(seg[1:]>=0))[0]
        fr=[z + seg[z]/(seg[z]-seg[z+1]) for z in zc]
        out.append((len(fr)-1)/((fr[-1]-fr[0])/sr) if len(fr)>2 else 0)
    return np.array(out)
for c in (0,1):
    f=freqs(x[:,c]); print('ch',c,' '.join(f'{v:.0f}' for v in f))
for t0,t1 in [(0.5,4),(4.5,6),(8.2,10)]:
    s=x[int(t0*sr):int(t1*sr)]
    print(t0,t1,'rms',np.sqrt((s**2).mean(0)).round(3),'LRcorr',np.corrcoef(s[:,0],s[:,1])[0,1].round(3))
