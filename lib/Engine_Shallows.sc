// Engine_Shallows
// a random-modulated short delay ("k-field") with an envelope-driven
// recovery low pass filter, after the analogue BBD pedal topology:
//
//   in -> input stage -> anti-alias LPF -> modulated delay -> noise -> recovery LPF/gate -> mix -> volume -> out
//                     \-> envelope follower ------------------------------^
//   pseudo-random stepped generator (RATE) -> integrator (DAMP) -> DEPTH -> delay time
//
// commands (all smoothed in the synth):
//   rate f      mean random events per second (0.05..30)
//   damp f      integrator time in seconds (0.002..8)
//   depth f     modulation depth 0..1 (depth^1.5 * 20 ms of sweep: finer at the low end)
//   time f      resting delay in seconds (0.0005..0.04)
//   lpg f       envelope amount to the recovery filter 0..1
//   floor f     recovery filter resting frequency in Hz (the "LPG adjust" trim)
//   mix f       0 = dry, 1 = wet (vibrato); equal-power crossfade
//   volume f    linear output gain (0..4)
//   input f     input stage gain in dB (-12..+12), soft-saturating
//   noise f     BBD-style hiss amount 0..1
//   stereo i    0 = mono (L+R summed, one field, same on both outs)
//               1 = wide (L and R processed separately, independent field per side)
//               2 = mono->wide (L+R summed into both lines, independent field per side: one guitar, stereo out)
//   bypass i    0/1, short crossfade to the untouched input
//   kick        force a new random step now (also rerolls the interval)
//
//   send_a f    level 0..1 to the fx mod's ~sendA bus (post-volume, includes bypass)
//   send_b f    level 0..1 to the fx mod's ~sendB bus
//               (fx mod: https://github.com/sixolet/fx or the sonocircuit fork; without it the
//               sends go to a private silent bus, never to the main output)
//
// polls: shallows_mod_l, shallows_mod_r (integrated modulation, -1..1),
//        shallows_step (latest random target, -1..1), shallows_open (recovery filter openness, 0..1)

Engine_Shallows : CroneEngine {
	var synth;
	var buses;
	var sinkBus; // owned fallback for the sends when the fx mod isn't there

	*new { arg context, doneCallback;
		^super.new(context, doneCallback);
	}

	// the k-field itself, shared by this engine and the fx mod effect (FxShallows).
	// It makes its own named controls (rate, damp, depth, time, lpg, floor, volume, input, noise,
	// stereo, t_kick); the caller gives the raw inputs plus mix and bypass, already smoothed (or
	// constants), and gets back (out: stereo array, modL, modR, step, open).
	// ctl (optional) replaces any of those controls with a signal of the caller's, in engine units
	// (volume linear, time in s, input in dB, stereo 0..2): the fx rack sends param values raw.
	*kfield { arg rawL, rawR, mix = 1, bypass = 0, ctl;
		var c = ctl ? ();
		var rate = c[\rate] ?? { \rate.kr(1.5) }, damp = c[\damp] ?? { \damp.kr(0.3) };
		var depth = c[\depth] ?? { \depth.kr(0.5) }, time = c[\time] ?? { \time.kr(0.008) };
		var lpg = c[\lpg] ?? { \lpg.kr(0.6) }, floor = c[\floor] ?? { \floor.kr(500) };
		var volume = c[\volume] ?? { \volume.kr(1) }, input = c[\input] ?? { \input.kr(0) };
		var noise = c[\noise] ?? { \noise.kr(0.15) }, stereo = c[\stereo] ?? { \stereo.kr(1) };
		var t_kick = c[\t_kick] ?? { \t_kick.tr(0) };

		// crossfaded routing weights, so switching modes doesn't click
		var sep = BinaryOpUGen('==', stereo, 1).lag(0.05);   // inputs kept separate (wide)
		var indep = (stereo > 0).lag(0.05);                // independent field on the right
		var sum = rawL + rawR;
		var drive = input.lag(0.05).dbamp;
		// input stage: gain into a gentle soft clip (linear for small signals)
		var stage = { arg x; ((x * drive * 1.2).tanh / 1.2) };
		var srcs = [
			stage.((sum * (1 - sep)) + (rawL * sep)),
			stage.((sum * (1 - sep)) + (rawR * sep))
		];

		var rateK = rate.lag(0.1).max(0.01);
		var dampK = damp.lag(0.1).max(0.002);
		var depthS = (depth.lag(0.1).max(0) ** 1.5) * 0.02; // up to 20 ms of sweep
		var timeK = time.lag(0.2);
		// sqrt curve: the first part of the knob already moves out of the muffled zone
		var lpgK = lpg.lag(0.05).max(0).sqrt;
		var floorK = floor.lag(0.1).clip(50, 12000);

		var fields = 2.collect { arg i;
			// pseudo random generator: random voltages at random intervals
			var trig = TDuty.kr(Dwhite(0.04, 2.0, inf) / rateK, t_kick) + t_kick;
			var step = Demand.kr(trig, 0, Dwhite(-1.0, 1.0, inf));
			// integrator + noise filter: DAMP sets the slope to the new value
			var mod = Lag.kr(Lag.kr(step, dampK * 0.5), dampK * 0.5);
			[mod, step]
		};
		var modL = fields[0][0];
		var modR = (fields[0][0] * (1 - indep)) + (fields[1][0] * indep);
		var mods = [modL, modR];

		// hiss: one source for both lines (the pedal is mono). White through a one-pole is within
		// ~3 dB of pink over 100 Hz-8 kHz at a fraction of PinkNoise's cost; x1.33 matches the old
		// level through the recovery filters
		var hiss = OnePole.ar(WhiteNoise.ar, 0.9) * (noise.lag(0.1).squared * 0.004 * 1.33);

		var opens = Array.newClear(2);
		var chans = 2.collect { arg i;
			var src = srcs[i];
			var dt = (timeK + (depthS * (mods[i] * 0.5 + 0.5))).clip(0.0005, 0.09);
			// K2A ramps linearly between control blocks: a smooth delay time, no zipper
			var dtA = K2A.ar(dt);
			// BBD bandwidth follows its clock: longer delay, darker line. Control rate: it only
			// follows the (slow) delay time, and an audio-rate cutoff recomputes the filter per sample.
			var aa = ((1024 / (2 * dt)) * 0.3).clip(1500, 16000);
			// CPU (Pi 3, AGENTS.md lesson 10): one anti-alias pole pair, and linear interpolation
			// (the recovery filters right after take the top octave anyway)
			var line = DelayL.ar(LPF.ar(src, 12000), 0.1, dtA);
			var wet, env, envN, open, cutoff;
			line = LPF.ar(line, aa);
			line = line + hiss;
			// envelope follower drives the recovery filter / gate
			env = Amplitude.kr(src, 0.004, 0.18);
			// envelope over the playing range: -54 dBFS -> 0, -6 dBFS -> 1
			envN = ((env.max(0.000001).ampdb + 54) / 48).clip(0, 1);
			// open: exponent of the cutoff sweep (log-frequency, floor..18 kHz). x1.3 keeps the
			// whole knob useful; only loud notes near full LPG pin it open. LPG 0 = resting floor.
			open = LagUD.kr((envN * lpgK * 1.3).clip(0, 1), 0.004, 0.09);
			opens[i] = open;
			cutoff = (floorK * ((18000 / floorK) ** open)).clip(40, 18000);
			wet = LPF.ar(RLPF.ar(line, cutoff, 0.8), (cutoff * 1.6).min(19000));
			wet = wet * open.linlin(0, 1, 0.55, 1);
			XFade2.ar(src, wet, mix * 2 - 1) * volume.lag(0.05)
		};

		// bypass follows the field routing: in the mono modes the (untouched) sum goes to both
		// sides, so a guitar in one jack doesn't collapse to one speaker when bypassed
		var dry = [(sum * (1 - sep)) + (rawL * sep), (sum * (1 - sep)) + (rawR * sep)];
		var final = LeakDC.ar(chans * (1 - bypass)) + (dry * bypass);
		^(out: final, modL: modL, modR: modR, step: fields[0][1], open: opens[0])
	}

	*synthDef {
		^SynthDef(\shallows_kfield, {
			arg inL = 0, inR = 1, out = 0,
			busModL = 0, busModR = 1, busStep = 2, busOpen = 3,
			mix = 0.5, bypass = 0,
			sendABus = 0, sendBBus = 0, sendA = 0, sendB = 0;
			var k = this.kfield(In.ar(inL), In.ar(inR), mix.lag(0.05), bypass.lag(0.02));
			Out.kr(busModL, k[\modL]);
			Out.kr(busModR, k[\modR]);
			Out.kr(busStep, k[\step]);
			Out.kr(busOpen, k[\open]);
			Out.ar(out, k[\out]);
			// the final output also feeds the fx mod sends (post-volume, like a pedal into the next one)
			Out.ar(sendABus, k[\out] * sendA.lag(0.05));
			Out.ar(sendBBus, k[\out] * sendB.lag(0.05));
		});
	}

	alloc {
		var sendBusA, sendBusB;
		buses = Array.fill(4, { Bus.control(context.server, 1) });
		// fx mod's global stereo send buses (sixolet/fx makes them at startup, the
		// sonocircuit fork at script_pre_init, before engine load)
		sendBusA = ~sendA;
		sendBusB = ~sendB;
		if(sendBusA.isNil or: { sendBusB.isNil }) {
			sinkBus = Bus.audio(context.server, 2);
			sendBusA = sendBusA ? sinkBus;
			sendBusB = sendBusB ? sinkBus;
			"Engine_Shallows: fx mod send buses not found; sends are silent".postln;
		};
		this.class.synthDef.send(context.server);
		context.server.sync;

		synth = Synth.new(\shallows_kfield, [
			\inL, context.in_b[0].index,
			\inR, context.in_b[1].index,
			\out, context.out_b.index,
			\busModL, buses[0].index,
			\busModR, buses[1].index,
			\busStep, buses[2].index,
			\busOpen, buses[3].index,
			\sendABus, sendBusA.index,
			\sendBBus, sendBusB.index
		], context.xg);

		[
			[\rate, 0.01, 30], [\damp, 0.002, 8], [\depth, 0, 1],
			[\time, 0.0005, 0.04], [\lpg, 0, 1], [\floor, 50, 12000],
			[\mix, 0, 1], [\volume, 0, 4], [\input, -24, 24], [\noise, 0, 1]
		].do { arg spec;
			var name = spec[0], lo = spec[1], hi = spec[2];
			this.addCommand(name, "f", { arg msg; synth.set(name, msg[1].clip(lo, hi)) });
		};
		this.addCommand(\stereo, "i", { arg msg; synth.set(\stereo, msg[1].clip(0, 2)) });
		this.addCommand(\bypass, "i", { arg msg; synth.set(\bypass, msg[1].clip(0, 1)) });
		this.addCommand(\kick, "", { synth.set(\t_kick, 1) });
		this.addCommand(\send_a, "f", { arg msg; synth.set(\sendA, msg[1].clip(0, 1)) });
		this.addCommand(\send_b, "f", { arg msg; synth.set(\sendB, msg[1].clip(0, 1)) });

		this.addPoll(\shallows_mod_l, { buses[0].getSynchronous });
		this.addPoll(\shallows_mod_r, { buses[1].getSynchronous });
		this.addPoll(\shallows_step, { buses[2].getSynchronous });
		this.addPoll(\shallows_open, { buses[3].getSynchronous });
	}

	free {
		if(synth.notNil) { synth.free; synth = nil };
		if(buses.notNil) { buses.do(_.free); buses = nil };
		if(sinkBus.notNil) { sinkBus.free; sinkBus = nil };
	}
}
