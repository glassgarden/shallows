// usage: sclang -l lang.yaml fx.scd <outdir> <fork|original>
// Checks FxShallows against an fx framework compiled beside it (no audio server needed):
// it registered with FxSetup, the slots build the right nodes in the right groups for that
// framework variant, /set reaches the synth, and kicks aren't stored. Then NRT-renders the
// \fxShallows synthdef on a 440 Hz pulsed tone to <outdir>/fx.wav.
var dir = thisProcess.argv[0];
var variant = thisProcess.argv[1] ? "fork";
var fails = 0;
var check = { arg what, ok; ("% %".format(if(ok) { "OK  " } { "FAIL" }, what)).postln; if(ok.not) { fails = fails + 1 } };
var fx, def, src, score, opts, got;

fork {
	// the fork has no getter for the plugin list
	fx = FxSetup.classVars[FxSetup.classVarNames.indexOf(\plugins)].detect { arg p; p.class == FxShallows };
	check.("registered with FxSetup (" ++ variant ++ ")", fx.notNil);
	if(variant == "fork") { FxSetup.alloc };
	FxSetup.dynamicInit;
	0.2.wait;

	fx.handleSlot(\insert);
	check.("insert: effect in the insert group", fx.syn.notNil and: { fx.syn.group == FxSetup.insertGroup });
	check.("insert: replacer " ++ fx.replacer.tryPerform(\defName), fx.replacer.notNil and: {
		fx.replacer.defName.asString == if(variant == "fork") { "FxReplacer" } { "replacer" } });

	fx.handleSlot(\sendA);
	check.("send a: replacer freed", fx.replacer.isNil);
	check.("send a: effect in the send group", fx.syn.notNil and: {
		fx.syn.group == if(variant == "fork") { FxSetup.sendGroup } { FxSetup.sendAGroup } });
	fx.handleSlot(\sendB);
	check.("send b: effect in the send group", fx.syn.notNil and: {
		fx.syn.group == if(variant == "fork") { FxSetup.sendGroup } { FxSetup.sendBGroup } });

	NetAddr.localAddr.sendMsg("/fx_shallows/set", "depth", 0.9);
	NetAddr.localAddr.sendMsg("/fx_shallows/set", "t_kick", 1);
	NetAddr.localAddr.sendMsg("/fx_shallows/slot", "none");
	0.3.wait;
	check.("/set stores depth", fx.params[\depth].equalWithPrecision(0.9, 1e-6));
	check.("/set doesn't store a kick", fx.params[\t_kick].isNil);
	check.("/slot none frees the effect", fx.syn.isNil and: { fx.slot == \none });

	// watching (see FxShallows.sc), with ourselves as matron
	FxShallows.matron = NetAddr.localAddr;
	OSCFunc({ arg msg; got = msg }, '/fx_shallows/field');
	NetAddr.localAddr.sendMsg("/fx_shallows/watch", 1);
	0.2.wait;
	check.("watch 1 stored for the next slot", fx.params[\watch] == 1);
	NetAddr.localAddr.sendMsg('/fxShallows', 1001, -1, 0.1, -0.2, 0.3, 0.4);
	0.2.wait;
	check.("a reading reaches matron as /fx_shallows/field", got.notNil and: { got.drop(1).collect(_.round(0.001)) == [0.1, -0.2, 0.3, 0.4] });
	FxShallows.leaseTime = 0.3;
	0.5.wait;
	got = nil;
	NetAddr.localAddr.sendMsg('/fxShallows', 1001, -1, 0.1, -0.2, 0.3, 0.4);
	0.2.wait;
	check.("a stale lease stops forwarding and watching", got.isNil and: { fx.params[\watch] == 0 });

	// the effect alone, full wet, on a pulsed 440 Hz tone
	def = SynthDescLib.global[\fxShallows].def;
	check.("synthdef \\fxShallows added", def.notNil);
	check.("it reports while watched (SendReply, \\watch)", def.children.any { arg u; u.isKindOf(SendReply) }
		and: { def.allControlNames.any { arg c; c.name == \watch } });
	src = SynthDef(\src, { arg out = 4;
		var env = Decay2.ar(Impulse.ar(1.0), 0.01, 0.8);
		var sig = SinOsc.ar(440) * (0.15 + (env * 0.35));
		Out.ar(out, [sig, sig]);
	});
	def.writeDefFile(dir); src.writeDefFile(dir);
	score = Score([
		[0.0, ['/d_load', dir +/+ "fxShallows.scsyndef"]],
		[0.0, ['/d_load', dir +/+ "src.scsyndef"]],
		[0.01, ['/s_new', \src, 1000, 0, 0, \out, 4]],
		[0.01, ['/s_new', \fxShallows, 1001, 3, 1000, \inBus, 4, \outBus, 0, \depth, 0.8]],
		[3.0, ['/n_set', 1001, \t_kick, 1]],
		[4.0, ['/c_get', 0]]
	]);
	opts = ServerOptions.new.numOutputBusChannels_(2).numInputBusChannels_(2).sampleRate_(48000);
	score.recordNRT(dir +/+ "fx.osc", dir +/+ "fx.wav", nil, 48000, "WAV", "float", opts, "", 4,
		{ "FX CHECKS %".format(if(fails == 0) { "PASSED" } { "FAILED: " ++ fails }).postln; "RENDER DONE".postln; 0.exit });
};
