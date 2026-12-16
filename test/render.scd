// usage: sclang -l lang.yaml render.scd <outdir> [stereo-mode 0|1|2] [both|left] [out-name] [send-a level]
// send A is pointed at the main output, so a level of 1 should exactly double the output RMS
// renders a 440 Hz pulsed tone through \shallows_kfield offline (NRT) to <outdir>/<out-name>
// 'left' feeds the tone into the left input only (a guitar in one jack)
var dir = thisProcess.argv[0];
var mode = (thisProcess.argv[1] ? "1").asInteger;
var feed = thisProcess.argv[2] ? "both";
var name = thisProcess.argv[3] ? "out.wav";
var sendA = (thisProcess.argv[4] ? "0").asFloat;
var def = Engine_Shallows.synthDef;
var src = SynthDef(\src, { arg out=4, right=1;
	var env = Decay2.ar(Impulse.ar(1.0), 0.01, 0.8);
	var sig = SinOsc.ar(440) * (0.15 + (env * 0.35));
	Out.ar(out, [sig, sig * right]);
});
var score, opts;
def.writeDefFile(dir); src.writeDefFile(dir);
score = Score([
	[0.0, ['/d_load', dir +/+ "shallows_kfield.scsyndef"]],
	[0.0, ['/d_load', dir +/+ "src.scsyndef"]],
	[0.01, ['/s_new', \src, 1000, 0, 0, \out, 4, \right, if(feed == "left") { 0 } { 1 }]],
	[0.01, ['/s_new', \shallows_kfield, 1001, 3, 1000, \inL, 4, \inR, 5, \out, 0,
		\mix, 1, \stereo, mode, \sendABus, 0, \sendA, sendA]],
	[4.0, ['/n_set', 1001, \damp, 1.0, \rate, 1.0]],
	[6.0, ['/n_set', 1001, \t_kick, 1]],
	[8.0, ['/n_set', 1001, \bypass, 1]],
	[10.0, ['/c_get', 0]]
]);
opts = ServerOptions.new.numOutputBusChannels_(2).numInputBusChannels_(2).sampleRate_(48000);
score.recordNRT(dir +/+ "score.osc", dir +/+ name, nil, 48000, "WAV", "float", opts, "", 10,
	{ "RENDER DONE".postln; 0.exit });
