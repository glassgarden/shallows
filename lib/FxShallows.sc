// FxShallows: the k-field as an effect for the norns fx mod, so other scripts can use it as an
// insert or on send a / send b. The Lua side is lib/mod.lua. Three frameworks:
//   vehka/fx (the rack): a native FxUnit named \shallows (*rackField), nothing else below applies
//   sixolet/fx and the sonocircuit fork: the v1 plugin interface, duck-typed (the rest of this class)
//
// norns compiles every .sc under dust/code, enabled mod or not. A class that inherits from
// FxBase, or names FxSetup in its code, would break SuperCollider for everyone who runs the
// shallows script without the fx mod installed. So this class names neither: it looks FxSetup up
// at runtime, registers only if it's there, and implements the plugin interface that FxSetup calls
// (addSynthdefs, listenOSC) itself. handleSlot follows FxBase, for both framework variants:
//   sonocircuit fork: FxSetup.sendGroup, \FxReplacer (inBus/outBus), replacer after the effect
//   sixolet original: ~sendAGroup/~sendBGroup, \replacer (in/out), effect at the head
//
// The effect is always full wet (mix 1, no bypass): the fx mod's insert dry/wet does the mixing,
// and a send's return is added to the dry signal already on the main bus.
//
// Watching (all frameworks): the SYSTEM > MODS page (lib/mod_menu.lua) sends /fx_shallows/watch 1
// while it's open, and renews it every second. The effect's synth then sends its field 30 times a
// second (SendReply '/fxShallows'), and sclang passes it to matron as
// /fx_shallows/field modL modR step open. A lease that isn't renewed for LEASE seconds (matron
// restarted with the page open) switches watching off, so other scripts don't get our OSC.

FxShallows {
	classvar setup, v1, lease;
	classvar <>matron; // where the field goes: matron, or a test's own address
	classvar <>leaseTime = 5; // seconds; the page renews every second
	var <syn, <slot, <params, <replacer, <drywet;

	*new {
		^super.new.init;
	}

	init {
		slot = \none;
		drywet = 1;
		params = (rate: 1.5, damp: 0.3, depth: 0.5, time: 0.008, lpg: 0.6, floor: 500,
			volume: 1, input: 0, noise: 0.15, stereo: 1);
	}

	*initClass {
		var rack = \FxUnit.asClass;
		lease = -inf;
		leaseTime = 5;
		StartUp.add {
			OSCdef(\fxShallowsWatch, { arg msg; this.watch(msg[1].asInteger > 0) }, '/fx_shallows/watch')
				.permanent_(true);
			OSCdef(\fxShallowsField, { arg msg; this.forward(msg) }, '/fxShallows').permanent_(true);
		};
		// vehka/fx (the rack): a native unit. Its FxSetup is a v1 shim; don't register there too.
		if(rack.notNil) {
			Class.initClassTree(rack);
			\FxRack.asClass !? { |r| Class.initClassTree(r) };
			rack.register(\shallows, { arg in; this.rackField(in) }, (title: "shallows", tail: 0.1));
			^this
		};
		setup = \FxSetup.asClass;
		if(setup.notNil) {
			// FxSetup.initClass resets its plugin list, so it must run before we register
			Class.initClassTree(setup);
			v1 = this.new;
			setup.register(v1);
		};
	}

	// The rack's unit: it supplies the I/O, dry/wet, bypass and fades, and sends param values as
	// the Lua params hold them (see lib/mod.lua), so convert them to engine units here.
	*rackField { arg in;
		var ctl = (
			volume: \volume_db.kr(0).dbamp,
			time: \time_ms.kr(8) * 0.001,
			input: Select.kr((\input_i.kr(2) - 1).clip(0, 2), [-6, 0, 6]),
			stereo: (\stereo_i.kr(2) - 1).clip(0, 2)
		);
		^this.watched(Engine_Shallows.kfield(in[0], in[1], 1, 0, ctl))
	}

	// the field's out, and its state for the mods page while \watch is on (see the top)
	*watched { arg field;
		SendReply.kr(Impulse.kr(30) * (\watch.kr(0) > 0), '/fxShallows',
			[field[\modL], field[\modR], field[\step], field[\open]]);
		^field[\out]
	}

	// the unit the params control: the rack's \shallows (not its copies), or the v1 plugin
	*watch { arg on;
		var unit = \FxUnit.asClass !? { arg u; u.find(\shallows) } ? v1;
		lease = if(on) { Main.elapsedTime } { -inf };
		unit !? { unit.set(\watch, on.binaryValue) };
	}

	*forward { arg msg;
		if(Main.elapsedTime - lease < leaseTime) {
			(matron ?? { NetAddr("127.0.0.1", 10111) }).sendMsg('/fx_shallows/field', *msg.drop(3));
		} {
			this.watch(false);
		};
	}

	set { arg key, value;
		// a kick is a one-off: don't store it, or every new slot would start with one
		if(key != \t_kick) { params[key] = value };
		if(syn.notNil) { syn.set(key, value) };
	}

	subPath { ^"/fx_shallows" }
	symbol { ^\fxShallows }

	addSynthdefs {
		SynthDef(\fxShallows, { arg inBus, outBus;
			var in = In.ar(inBus, 2);
			Out.ar(outBus, FxShallows.watched(Engine_Shallows.kfield(in[0], in[1], 1, 0)));
		}).add;
	}

	// the fork has a single send group; the original has one per send
	sendGroup { arg which;
		if(setup.respondsTo(\sendGroup)) { ^setup.sendGroup };
		^if(which == \sendA) { ~sendAGroup } { ~sendBGroup };
	}

	handleSlot { arg newSlot;
		var forked = setup.respondsTo(\sendGroup);
		var group, bus;
		if(newSlot == slot) { ^this };
		// after a script change the fx groups (and our nodes) are already gone: freeing a stale
		// node only posts a FAILURE /n_free line, as it does for FxBase
		if(syn.notNil) { syn.free; syn = nil };
		if(replacer.notNil) { replacer.free; replacer = nil };
		switch(newSlot)
		{ \sendA } { group = this.sendGroup(\sendA); bus = ~sendA }
		{ \sendB } { group = this.sendGroup(\sendB); bus = ~sendB }
		{ \insert } {
			group = setup.insertGroup;
			if(group.notNil) {
				if(forked) {
					syn = Synth.new(this.symbol, [\inBus, Server.default.outputBus, \outBus, setup.wet]
						++ params.asPairs, group, \addToTail);
					replacer = Synth.new(\FxReplacer, [\inBus, setup.wet,
						\outBus, Server.default.outputBus, \drywet, drywet], group, \addToTail);
				} {
					replacer = Synth.new(\replacer, [\in, setup.wet,
						\out, Server.default.outputBus, \drywet, drywet], group, \addToTail);
					syn = Synth.new(this.symbol, [\inBus, Server.default.outputBus, \outBus, setup.wet]
						++ params.asPairs, group, \addToHead);
				};
			};
			group = nil; // done
		};
		if(group.notNil and: { bus.notNil }) {
			syn = Synth.new(this.symbol, [\inBus, bus, \outBus, Server.default.outputBus]
				++ params.asPairs, group);
		};
		slot = newSlot;
		"fx_shallows: slot %\n".postf(slot);
	}

	listenOSC {
		OSCFunc.new({ arg msg;
			this.handleSlot(msg[1].asSymbol);
		}, this.subPath ++ "/slot");

		OSCFunc.new({ arg msg;
			var key = msg[1].asSymbol, value = msg[2].asFloat;
			if(key == \drywet) {
				drywet = value;
				if(replacer.notNil) { replacer.set(\drywet, value) };
			} {
				this.set(key, value);
			};
		}, this.subPath ++ "/set");
	}
}
