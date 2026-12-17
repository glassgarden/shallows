// usage: sclang -l lang.yaml fx_rack.scd <outdir>
// FxShallows against the vehka/fx rack (v2 branch) compiled beside it: shallows must be a native
// FxUnit (not a v1 legacy plugin), and its def must run in the rack's wrapper. NRT-renders a
// 440 Hz pulsed tone through it in place on bus 0, full wet, to <outdir>/fx_rack.wav; at 2 s
// volume_db drops to -6 (RMS should halve), at 3 s t_kick fires.
var dir = thisProcess.argv[0];
var fails = 0;
var check = { arg what, ok; ("% %".format(if(ok) { "OK  " } { "FAIL" }, what)).postln; if(ok.not) { fails = fails + 1 } };
var unit = FxUnit.all[\shallows];
var def, src, score, opts, got;

check.("native unit \\shallows registered", unit.notNil and: { unit.isLegacy.not });
check.("no v1 legacy unit", FxUnit.all[\fx_shallows].isNil);
check.("no auto params from the SC side (Lua declares them)", unit.notNil and: { unit.specs.isEmpty });
def = unit.buildDef;
check.("def builds: " ++ def.name, def.notNil);
check.("def reports while watched (SendReply, \\watch)", def.children.any { arg u; u.isKindOf(SendReply) }
	and: { def.allControlNames.any { arg c; c.name == \watch } });
fork {
// watching: /fx_shallows/watch sets the unit's \watch; readings go to matron while the lease is
// fresh, and a stale lease switches watching off. Matron is ourselves here.
FxShallows.matron = NetAddr.localAddr;
OSCFunc({ arg msg; got = msg }, '/fx_shallows/field');
NetAddr.localAddr.sendMsg('/fx_shallows/watch', 1);
0.2.wait;
check.("watch 1 sets the unit's \\watch", unit.params[\watch] == 1);
NetAddr.localAddr.sendMsg('/fxShallows', 1001, -1, 0.1, -0.2, 0.3, 0.4);
0.2.wait;
check.("a reading reaches matron as /fx_shallows/field", got.notNil and: { got.drop(1).collect(_.round(0.001)) == [0.1, -0.2, 0.3, 0.4] });
FxShallows.leaseTime = 0.3;
0.5.wait;
got = nil;
NetAddr.localAddr.sendMsg('/fxShallows', 1001, -1, 0.1, -0.2, 0.3, 0.4);
0.2.wait;
check.("a stale lease stops forwarding and watching", got.isNil and: { unit.params[\watch] == 0 });
NetAddr.localAddr.sendMsg('/fx_shallows/watch', 1);
NetAddr.localAddr.sendMsg('/fx_shallows/watch', 0);
0.2.wait;
check.("watch 0 switches it off", unit.params[\watch] == 0);
src = SynthDef(\src, { arg out = 0;
	var env = Decay2.ar(Impulse.ar(1.0), 0.01, 0.8);
	var sig = SinOsc.ar(440) * (0.15 + (env * 0.35));
	Out.ar(out, [sig, sig]);
});
def.writeDefFile(dir); src.writeDefFile(dir);
score = Score([
	[0.0, ['/d_load', dir +/+ def.name ++ ".scsyndef"]],
	[0.0, ['/d_load', dir +/+ "src.scsyndef"]],
	[0.01, ['/s_new', \src, 1000, 0, 0, \out, 0]],
	[0.01, ['/s_new', def.name, 1001, 3, 1000, \fx_bus, 0, \fx_mix, 1, \depth, 0.8,
		\input_i, 2, \stereo_i, 2, \time_ms, 8, \volume_db, 0]],
	[2.0, ['/n_set', 1001, \volume_db, -6]],
	[3.0, ['/n_set', 1001, \t_kick, 1]],
	[4.0, ['/c_get', 0]]
]);
opts = ServerOptions.new.numOutputBusChannels_(2).numInputBusChannels_(2).sampleRate_(48000);
score.recordNRT(dir +/+ "fx_rack.osc", dir +/+ "fx_rack.wav", nil, 48000, "WAV", "float", opts, "", 4,
	{ "FX CHECKS %".format(if(fails == 0) { "PASSED" } { "FAILED: " ++ fails }).postln; "RENDER DONE".postln; 0.exit });
};
