# spectral centroid and level of each 1 s LPG step in lpg.wav (skips the first 0.3 s of each step)
import sys, numpy as np, soundfile as sf
x, sr = sf.read(sys.argv[1]); x = x[:, 0]
steps = [0, 0.1, 0.25, 0.5, 0.75, 1.0]
for i, v in enumerate(steps):
    seg = x[int((i + 0.3) * sr):int((i + 1) * sr)]
    mag = np.abs(np.fft.rfft(seg * np.hanning(len(seg))))
    f = np.fft.rfftfreq(len(seg), 1 / sr)
    c = (f * mag).sum() / mag.sum()
    print(f"lpg {v:4.2f}  centroid {c:7.0f} Hz  rms {20*np.log10(np.sqrt((seg**2).mean())+1e-12):6.1f} dB")
