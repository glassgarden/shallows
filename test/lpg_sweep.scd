// usage: sclang -l lang.yaml lpg_sweep.scd <outdir> [level-dBFS]
// LPG brightness sweep: a 110 Hz saw at a steady level, fully wet, no modulation;
// lpg steps through 0, .1, .25, .5, .75, 1 (1 s each). lpg_analyze.py reads the centroid per step.
var dir = thisProcess.argv[0];
var db = (thisProcess.argv[1] ? "-18").asFloat;
var def = Engine_Shallows.synthDef;
var src = SynthDef(\sawsrc, { arg out=4, amp=0.1;
	var sig = Saw.ar(110) * amp;
	Out.ar(out, [sig, sig]);
});
var steps = [0, 0.1, 0.25, 0.5, 0.75, 1.0];
var score, opts, events;
def.writeDefFile(dir); src.writeDefFile(dir);
events = [
	[0.0, ['/d_load', dir +/+ "shallows_kfield.scsyndef"]],
	[0.0, ['/d_load', dir +/+ "sawsrc.scsyndef"]],
	[0.01, ['/s_new', \sawsrc, 1000, 0, 0, \out, 4, \amp, db.dbamp]],
	[0.01, ['/s_new', \shallows_kfield, 1001, 3, 1000, \inL, 4, \inR, 5, \out, 0,
		\mix, 1, \depth, 0, \noise, 0, \lpg, steps[0]]]
];
steps.do { |v, i| events = events.add([i * 1.0 + 0.01, ['/n_set', 1001, \lpg, v]]) };
events = events.add([steps.size * 1.0, ['/c_get', 0]]);
score = Score(events);
opts = ServerOptions.new.numOutputBusChannels_(2).numInputBusChannels_(2).sampleRate_(48000);
score.recordNRT(dir +/+ "lpg.osc", dir +/+ "lpg.wav", nil, 48000, "WAV", "float", opts, "", steps.size,
	{ "RENDER DONE".postln; 0.exit });
