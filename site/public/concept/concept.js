(function () {
  'use strict';

  /* =======================================================================
     1. FAITHFUL PORT OF BinauralAudioEngine (xray-controller.ts)
     ======================================================================= */
  const DEFAULT_INTERACTIVE_SELECTOR =
    'a, button, input, textarea, select, [contenteditable="true"], [contenteditable=""], [data-no-peel], .file-row';

  const FORCE_MOUSE_DOWN =
    typeof MouseEvent !== 'undefined' && 'WEBKIT_FORCE_AT_MOUSE_DOWN' in MouseEvent
      ? Number(MouseEvent.WEBKIT_FORCE_AT_MOUSE_DOWN)
      : 1.0;

  const FORCE_DEEP_DOWN =
    typeof MouseEvent !== 'undefined' && 'WEBKIT_FORCE_AT_FORCE_MOUSE_DOWN' in MouseEvent
      ? Number(MouseEvent.WEBKIT_FORCE_AT_FORCE_MOUSE_DOWN)
      : 2.0;

  function clamp(value, min, max) {
    return value < min ? min : value > max ? max : value;
  }

  function safeStorageGet(key) {
    try { return window.localStorage.getItem(key); } catch (_) { return null; }
  }

  function safeStorageSet(key, value) {
    try { window.localStorage.setItem(key, value); } catch (_) {}
  }

  class BinauralAudioEngine {
    constructor(options = {}) {
      this.ctx = null;
      this.master = null;
      this.noiseBuffer = null;
      this.peelOscLow = null;
      this.peelOscHigh = null;
      this.peelFilter = null;
      this.peelGain = null;
      this.peelPanner = null;
      this.enabled = false;
      this.storageKey = options.storageKey === undefined ? 'twin-panes:binaural-audio' : options.storageKey;
      this.masterGainLevel = clamp(options.masterGain ?? 0.08, 0.01, 0.25);
      this.detents = options.dividerDetents ?? [0.33, 0.5, 0.67];
      this.lastDividerRatio = null;
      this.lastDetentAt = 0;
    }

    getSavedPreference() {
      if (!this.storageKey) return false;
      return safeStorageGet(this.storageKey) === '1';
    }

    isEnabled() { return this.enabled; }

    enable() {
      if (typeof window === 'undefined') return false;
      const AudioCtx = window.AudioContext || window.webkitAudioContext;
      if (!AudioCtx) return false;

      if (!this.ctx) {
        this.ctx = new AudioCtx();
        this.master = this.ctx.createGain();
        this.master.gain.value = this.masterGainLevel;
        this.master.connect(this.ctx.destination);
        this.noiseBuffer = this.createNoiseBuffer(this.ctx, 0.12);
        this.initPeelVoice(this.ctx, this.master);
      }

      if (this.ctx.state === 'suspended') {
        this.ctx.resume().catch(() => {});
      }

      this.enabled = true;
      if (this.storageKey) safeStorageSet(this.storageKey, '1');
      return true;
    }

    disable() {
      this.enabled = false;
      this.updatePeel(0, 0);
      if (this.storageKey) safeStorageSet(this.storageKey, '0');
      if (this.ctx && this.ctx.state === 'running') {
        this.ctx.suspend().catch(() => {});
      }
    }

    toggle() {
      if (this.enabled) { this.disable(); return false; }
      return this.enable();
    }

    playPaneTick(side) {
      if (!this.ready()) return;
      const ctx = this.ctx;
      const now = ctx.currentTime;
      const pan = side === 'left' ? -0.7 : 0.7;
      const panner = this.createPanner(ctx, pan);
      const noise = ctx.createBufferSource();
      noise.buffer = this.noiseBuffer;
      const filter = ctx.createBiquadFilter();
      const env = ctx.createGain();

      if (side === 'left') {
        filter.type = 'highpass';
        filter.frequency.setValueAtTime(1800, now);
        env.gain.setValueAtTime(0.85, now);
        env.gain.exponentialRampToValueAtTime(0.0001, now + 0.014);

        noise.connect(filter).connect(env).connect(panner).connect(this.master);
        noise.start(now);
        noise.stop(now + 0.016);
        noise.onended = () => {
          noise.disconnect(); filter.disconnect(); env.disconnect(); panner.disconnect();
        };
      } else {
        filter.type = 'bandpass';
        filter.frequency.setValueAtTime(900, now);
        filter.Q.setValueAtTime(1.4, now);
        env.gain.setValueAtTime(0.65, now);
        env.gain.exponentialRampToValueAtTime(0.0001, now + 0.018);

        const osc = ctx.createOscillator();
        const oscEnv = ctx.createGain();
        osc.type = 'sine';
        osc.frequency.setValueAtTime(420, now);
        osc.frequency.exponentialRampToValueAtTime(260, now + 0.018);
        oscEnv.gain.setValueAtTime(0.45, now);
        oscEnv.gain.exponentialRampToValueAtTime(0.0001, now + 0.018);

        noise.connect(filter).connect(env).connect(panner);
        osc.connect(oscEnv).connect(panner);
        panner.connect(this.master);

        noise.start(now);
        noise.stop(now + 0.02);
        osc.start(now);
        osc.stop(now + 0.02);
        osc.onended = () => {
          noise.disconnect(); filter.disconnect(); env.disconnect();
          osc.disconnect(); oscEnv.disconnect(); panner.disconnect();
        };
      }
    }

    playTransferSweep(direction) {
      if (!this.ready()) return;
      const ctx = this.ctx;
      const now = ctx.currentTime;
      const duration = 0.09;
      const startPan = direction === 'left-to-right' ? -0.7 : 0.7;
      const endPan = -startPan;

      const noise = ctx.createBufferSource();
      noise.buffer = this.noiseBuffer;

      const filter = ctx.createBiquadFilter();
      filter.type = 'bandpass';
      filter.Q.setValueAtTime(2.2, now);
      filter.frequency.setValueAtTime(direction === 'left-to-right' ? 520 : 880, now);
      filter.frequency.exponentialRampToValueAtTime(direction === 'left-to-right' ? 960 : 480, now + duration);

      const env = ctx.createGain();
      env.gain.setValueAtTime(0.0001, now);
      env.gain.linearRampToValueAtTime(0.55, now + 0.022);
      env.gain.exponentialRampToValueAtTime(0.0001, now + duration);

      const panner = this.createPanner(ctx, startPan);
      if (typeof StereoPannerNode !== 'undefined' && panner instanceof StereoPannerNode) {
        panner.pan.linearRampToValueAtTime(endPan, now + duration);
      }

      noise.connect(filter).connect(env).connect(panner).connect(this.master);
      noise.start(now);
      noise.stop(now + duration + 0.005);
      noise.onended = () => {
        noise.disconnect(); filter.disconnect(); env.disconnect(); panner.disconnect();
      };
    }

    updateDividerPosition(ratio) {
      const clamped = clamp(ratio, 0, 1);
      if (this.lastDividerRatio !== null) {
        const prev = this.lastDividerRatio;
        for (const detent of this.detents) {
          if ((prev < detent && clamped >= detent) || (prev > detent && clamped <= detent)) {
            this.playDividerDetent(detent);
            break;
          }
        }
      }
      this.lastDividerRatio = clamped;
    }

    resetDividerTracking() { this.lastDividerRatio = null; }

    playDividerDetent(ratio) {
      if (!this.ready()) return;
      const nowMs = performance.now();
      if (nowMs - this.lastDetentAt < 35) return;
      this.lastDetentAt = nowMs;

      const ctx = this.ctx;
      const now = ctx.currentTime;
      const pan = clamp(ratio * 1.4 - 0.7, -0.7, 0.7);
      const panner = this.createPanner(ctx, pan);

      const noise = ctx.createBufferSource();
      noise.buffer = this.noiseBuffer;

      const filter = ctx.createBiquadFilter();
      filter.type = 'bandpass';
      filter.frequency.setValueAtTime(2400, now);
      filter.Q.setValueAtTime(4.0, now);

      const env = ctx.createGain();
      env.gain.setValueAtTime(0.9, now);
      env.gain.exponentialRampToValueAtTime(0.0001, now + 0.008);

      noise.connect(filter).connect(env).connect(panner).connect(this.master);
      noise.start(now);
      noise.stop(now + 0.01);
      noise.onended = () => {
        noise.disconnect(); filter.disconnect(); env.disconnect(); panner.disconnect();
      };
    }

    updatePeel(intensity, pan) {
      if (!this.ctx || !this.peelGain || !this.peelFilter) return;
      const now = this.ctx.currentTime;
      const clampedIntensity = this.enabled ? clamp(intensity, 0, 1) : 0;
      const targetGain = clampedIntensity > 0.005 ? clampedIntensity * 0.35 : 0;
      const targetCutoff = 300 + clampedIntensity * 1100;

      this.peelGain.gain.setTargetAtTime(targetGain, now, 0.025);
      this.peelFilter.frequency.setTargetAtTime(targetCutoff, now, 0.03);
      if (this.peelPanner) {
        this.peelPanner.pan.setTargetAtTime(clamp(pan, -0.7, 0.7), now, 0.03);
      }
    }

    playReleaseClick(pan = 0) {
      if (!this.ready()) return;
      const ctx = this.ctx;
      const now = ctx.currentTime;
      const panner = this.createPanner(ctx, clamp(pan, -0.7, 0.7));

      const osc = ctx.createOscillator();
      osc.type = 'sine';
      osc.frequency.setValueAtTime(600, now);
      osc.frequency.exponentialRampToValueAtTime(220, now + 0.016);

      const env = ctx.createGain();
      env.gain.setValueAtTime(0.45, now);
      env.gain.exponentialRampToValueAtTime(0.0001, now + 0.016);

      osc.connect(env).connect(panner).connect(this.master);
      osc.start(now);
      osc.stop(now + 0.018);
      osc.onended = () => {
        osc.disconnect(); env.disconnect(); panner.disconnect();
      };
    }

    ready() {
      return this.enabled && this.ctx !== null && this.master !== null && this.noiseBuffer !== null && this.ctx.state === 'running';
    }

    createNoiseBuffer(ctx, durationSec) {
      const length = Math.max(1, Math.floor(ctx.sampleRate * durationSec));
      const buffer = ctx.createBuffer(1, length, ctx.sampleRate);
      const channel = buffer.getChannelData(0);
      for (let i = 0; i < length; i++) channel[i] = Math.random() * 2 - 1;
      return buffer;
    }

    createPanner(ctx, pan) {
      if (typeof ctx.createStereoPanner === 'function') {
        const node = ctx.createStereoPanner();
        node.pan.setValueAtTime(clamp(pan, -1, 1), ctx.currentTime);
        return node;
      }
      return ctx.createGain();
    }

    initPeelVoice(ctx, dest) {
      const low = ctx.createOscillator();
      const high = ctx.createOscillator();
      low.type = 'sine';
      high.type = 'sine';
      low.frequency.value = 160;
      high.frequency.value = 320;

      const highTrim = ctx.createGain();
      highTrim.gain.value = 0.45;

      const filter = ctx.createBiquadFilter();
      filter.type = 'lowpass';
      filter.frequency.value = 300;
      filter.Q.value = 0.9;

      const gain = ctx.createGain();
      gain.gain.value = 0;

      const panner = typeof ctx.createStereoPanner === 'function' ? ctx.createStereoPanner() : null;

      low.connect(filter);
      high.connect(highTrim).connect(filter);
      filter.connect(gain);
      if (panner) gain.connect(panner).connect(dest);
      else gain.connect(dest);

      low.start();
      high.start();

      this.peelOscLow = low;
      this.peelOscHigh = high;
      this.peelFilter = filter;
      this.peelGain = gain;
      this.peelPanner = panner;
    }
  }

  /* =======================================================================
     2. FAITHFUL PORT OF XRayController (xray-controller.ts)
        + Double-Tap ⌥ Lock + Capture-Phase Option-Click Guard
     ======================================================================= */
  class XRayController {
    constructor(options = {}) {
      this.root = options.root ?? document.documentElement;
      this.audio = options.audio;
      this.interactiveSelector = options.interactiveSelector ?? DEFAULT_INTERACTIVE_SELECTOR;
      this.enableShiftHover = options.enableShiftHover ?? true;
      this.localizedRadius = options.localizedRadius ?? 220;
      this.maxForceRadius = options.maxForceRadius ?? 280;
      this.touchRadius = options.touchRadius ?? 140;
      this.touchOffsetY = options.touchOffsetY ?? -48;
      this.holdDelayMs = options.holdDelayMs ?? 180;
      this.touchHoldDelayMs = options.touchHoldDelayMs ?? 220;
      this.moveTolerancePx = options.moveTolerancePx ?? 6;
      this.onStateChange = options.onStateChange;
      this.onFrame = options.onFrame;

      this.vw = 1280;
      this.vh = 800;
      this.globalRadius = 1600;

      this.curX = 640;
      this.curY = 400;
      this.curR = 0;
      this.curIntensity = 0;

      this.targetX = 640;
      this.targetY = 400;
      this.targetR = 0;
      this.targetIntensity = 0;

      this.velR = 0;
      this.rafId = null;
      this.lastFrameMs = 0;

      this.altHeld = false;
      this.locked = false;
      this.forcePeeling = false;
      this.holdPeeling = false;
      this.shiftPeeling = false;
      this.touchPeeling = false;
      this.activeTouchId = null;

      // Double-tap Alt tracking
      this.lastAltTapAt = 0;
      this.altCleanPress = false;

      this.holdTimer = null;
      this.touchTimer = null;
      this.downX = 0;
      this.downY = 0;
      this.pointerKnown = false;

      this.mode = 'idle';
      this.destroyed = false;

      this.updateViewport();
      this.curX = this.targetX = this.vw * 0.5;
      this.curY = this.targetY = this.vh * 0.5;

      this.reducedMotionQuery = window.matchMedia('(prefers-reduced-motion: reduce)');
      this.reducedMotion = this.reducedMotionQuery.matches;
      this.root.dataset.xrayReducedMotion = String(this.reducedMotion);
      this.root.dataset.xrayLocked = 'false';

      this.onResize = this.onResize.bind(this);
      this.onReducedMotionChange = this.onReducedMotionChange.bind(this);
      this.onKeyDown = this.onKeyDown.bind(this);
      this.onKeyUp = this.onKeyUp.bind(this);
      this.onWindowBlur = this.onWindowBlur.bind(this);
      this.onVisibilityChange = this.onVisibilityChange.bind(this);
      this.onForceWillBegin = this.onForceWillBegin.bind(this);
      this.onForceChanged = this.onForceChanged.bind(this);
      this.onForceUp = this.onForceUp.bind(this);
      this.onPointerDown = this.onPointerDown.bind(this);
      this.onPointerMove = this.onPointerMove.bind(this);
      this.onPointerUp = this.onPointerUp.bind(this);
      this.onTouchStart = this.onTouchStart.bind(this);
      this.onTouchMoveGuard = this.onTouchMoveGuard.bind(this);
      this.onTouchMoveActive = this.onTouchMoveActive.bind(this);
      this.onTouchEnd = this.onTouchEnd.bind(this);
      this.onCaptureClick = this.onCaptureClick.bind(this);
      this.tick = this.tick.bind(this);

      this.writeCssVars();
      this.syncModeAttr('idle');
      this.bindEvents();
    }

    getState() {
      return {
        mode: this.mode,
        locked: this.locked,
        audioEnabled: this.audio ? this.audio.isEnabled() : false,
        reducedMotion: this.reducedMotion
      };
    }

    setLocked(locked) {
      if (this.destroyed || this.locked === locked) return;
      const wasActive = this.mode !== 'idle';
      this.locked = locked;
      this.root.dataset.xrayLocked = String(locked);
      if (!locked && !this.altHeld && wasActive) {
        if (this.audio) this.audio.playReleaseClick(0);
      }
      this.recomputeTarget();
      this.emitState();
    }

    toggleLock() {
      this.setLocked(!this.locked);
      return this.locked;
    }

    toggleAudio() {
      if (!this.audio) return false;
      const enabled = this.audio.toggle();
      this.emitState();
      return enabled;
    }

    bindEvents() {
      window.addEventListener('resize', this.onResize, { passive: true });
      window.addEventListener('keydown', this.onKeyDown);
      window.addEventListener('keyup', this.onKeyUp);
      window.addEventListener('blur', this.onWindowBlur);
      document.addEventListener('visibilitychange', this.onVisibilityChange);
      // Capture-phase Option-click guard
      document.addEventListener('click', this.onCaptureClick, { capture: true });

      window.addEventListener('webkitmouseforcewillbegin', this.onForceWillBegin, { passive: false });
      window.addEventListener('webkitmouseforcechanged', this.onForceChanged, { passive: true });
      window.addEventListener('webkitmouseforceup', this.onForceUp, { passive: true });

      window.addEventListener('pointerdown', this.onPointerDown, { passive: true });
      window.addEventListener('pointermove', this.onPointerMove, { passive: true });
      window.addEventListener('pointerup', this.onPointerUp, { passive: true });
      window.addEventListener('pointercancel', this.onPointerUp, { passive: true });

      window.addEventListener('touchstart', this.onTouchStart, { passive: true });
      window.addEventListener('touchend', this.onTouchEnd, { passive: true });
      window.addEventListener('touchcancel', this.onTouchEnd, { passive: true });

      if (this.reducedMotionQuery && this.reducedMotionQuery.addEventListener) {
        this.reducedMotionQuery.addEventListener('change', this.onReducedMotionChange);
      }
    }

    onCaptureClick(e) {
      if (!e.altKey) return;
      const el = e.target instanceof Element ? e.target.closest('a, [data-download-guard]') : null;
      if (el) {
        e.preventDefault();
        e.stopPropagation();
      }
    }

    updateViewport() {
      this.vw = window.innerWidth || 1280;
      this.vh = window.innerHeight || 800;
      this.globalRadius = Math.ceil(Math.hypot(this.vw, this.vh));
    }

    onResize() {
      this.updateViewport();
      if (this.mode === 'global') {
        this.targetR = this.globalRadius;
        this.ensureLoop();
      }
    }

    onReducedMotionChange(e) {
      this.reducedMotion = e.matches;
      this.root.dataset.xrayReducedMotion = String(this.reducedMotion);
      this.recomputeTarget();
      this.emitState();
    }

    onKeyDown(e) {
      if (e.key !== 'Alt') {
        this.altCleanPress = false;
      }

      if (e.key === 'Alt' && !this.altHeld && !this.isTypingTarget(e.target)) {
        this.altHeld = true;
        this.altCleanPress = true;
        if (!this.pointerKnown) {
          this.targetX = this.vw * 0.5;
          this.targetY = this.vh * 0.5;
        }
        this.recomputeTarget();
      } else if (
        e.key === 'Shift' &&
        this.enableShiftHover &&
        this.pointerKnown &&
        !this.isTypingTarget(e.target) &&
        !this.hasActiveSelection()
      ) {
        this.shiftPeeling = true;
        this.recomputeTarget();
      } else if (e.key === 'Escape' && this.locked) {
        this.setLocked(false);
      }
    }

    onKeyUp(e) {
      if (e.key === 'Alt' && this.altHeld) {
        this.altHeld = false;
        const now = performance.now();
        if (this.altCleanPress) {
          if (now - this.lastAltTapAt <= 320) {
            this.lastAltTapAt = 0;
            this.toggleLock();
            return;
          }
          this.lastAltTapAt = now;
        }
        if (!this.locked && this.audio) {
          this.audio.playReleaseClick(0);
        }
        this.recomputeTarget();
      } else if (e.key === 'Shift' && this.shiftPeeling) {
        this.shiftPeeling = false;
        this.recomputeTarget();
      }
    }

    onWindowBlur() { this.releaseTransientInputs(); }
    onVisibilityChange() { if (document.hidden) this.releaseTransientInputs(); }

    releaseTransientInputs() {
      const wasActive = this.altHeld || this.forcePeeling || this.holdPeeling || this.shiftPeeling || this.touchPeeling;
      this.clearTimers();
      this.detachActiveTouchMove();
      this.altHeld = false;
      this.forcePeeling = false;
      this.holdPeeling = false;
      this.shiftPeeling = false;
      this.touchPeeling = false;
      this.activeTouchId = null;
      if (wasActive && !this.locked) this.recomputeTarget();
    }

    onForceWillBegin(e) {
      if (this.isInteractiveTarget(e.target)) return;
      e.preventDefault();
    }

    onForceChanged(e) {
      if (typeof e.webkitForce !== 'number') return;
      const force = e.webkitForce;
      this.pointerKnown = true;
      this.targetX = e.clientX;
      this.targetY = e.clientY;

      const threshold = FORCE_MOUSE_DOWN + 0.15;
      if (force > threshold) {
        if (this.isInteractiveTarget(e.target) && !this.forcePeeling) return;
        this.clearHoldTimer();
        this.forcePeeling = true;

        const denom = Math.max(0.2, FORCE_DEEP_DOWN - threshold);
        const rawNormalized = (force - threshold) / denom;
        const intensity = clamp(rawNormalized, 0, 1);
        const overshoot = clamp(rawNormalized - 1, 0, 0.5) * 2;
        const baseRadius = 240;

        if (!this.locked && !this.altHeld) {
          this.targetIntensity = intensity;
          this.targetR = intensity * baseRadius + overshoot * (this.maxForceRadius - baseRadius);
          this.syncModeAttr('localized');
          this.ensureLoop();
        }
      } else if (this.forcePeeling) {
        this.forcePeeling = false;
        if (!this.locked && !this.altHeld && this.audio) {
          this.audio.playReleaseClick(this.panFromX(e.clientX));
        }
        this.recomputeTarget();
      }
    }

    onForceUp(e) {
      if (!this.forcePeeling) return;
      this.forcePeeling = false;
      if (!this.locked && !this.altHeld && this.audio) {
        this.audio.playReleaseClick(this.panFromX(e.clientX));
      }
      this.recomputeTarget();
    }

    onPointerDown(e) {
      if (e.pointerType === 'touch' || e.button !== 0) return;
      this.pointerKnown = true;
      this.downX = e.clientX;
      this.downY = e.clientY;
      this.targetX = e.clientX;
      this.targetY = e.clientY;

      if (this.isInteractiveTarget(e.target) || this.forcePeeling) return;

      this.clearHoldTimer();
      this.holdTimer = window.setTimeout(() => {
        this.holdTimer = null;
        if (this.forcePeeling || this.hasActiveSelection()) return;
        this.holdPeeling = true;
        this.recomputeTarget();
      }, this.holdDelayMs);
    }

    onPointerMove(e) {
      if (e.pointerType === 'touch') return;
      this.pointerKnown = true;
      this.targetX = e.clientX;
      this.targetY = e.clientY;

      if (this.holdTimer !== null) {
        const dist = Math.hypot(e.clientX - this.downX, e.clientY - this.downY);
        if (dist > this.moveTolerancePx) this.clearHoldTimer();
      }

      if (this.enableShiftHover) {
        const wantsShiftPeel =
          e.shiftKey &&
          e.buttons === 0 &&
          !this.hasActiveSelection() &&
          !this.isTypingTarget(document.activeElement);
        if (wantsShiftPeel !== this.shiftPeeling) {
          this.shiftPeeling = wantsShiftPeel;
          this.recomputeTarget();
        }
      }

      if (this.mode !== 'idle') this.ensureLoop();
    }

    onPointerUp(e) {
      if (e.pointerType === 'touch') return;
      this.clearHoldTimer();
      const wasPeeling = this.holdPeeling || this.forcePeeling;
      this.holdPeeling = false;
      this.forcePeeling = false;
      if (wasPeeling && !this.locked && !this.altHeld && this.audio) {
        this.audio.playReleaseClick(this.panFromX(e.clientX));
      }
      if (wasPeeling) this.recomputeTarget();
    }

    onTouchStart(e) {
      if (e.touches.length !== 1) { this.cancelTouchPeel(); return; }
      const touch = e.touches[0];
      if (this.isInteractiveTarget(e.target)) return;

      this.activeTouchId = touch.identifier;
      this.downX = touch.clientX;
      this.downY = touch.clientY;
      this.targetX = touch.clientX;
      this.targetY = clamp(touch.clientY + this.touchOffsetY, 24, this.vh - 24);
      this.pointerKnown = true;

      window.addEventListener('touchmove', this.onTouchMoveGuard, { passive: true });
      this.clearTouchTimer();
      this.touchTimer = window.setTimeout(() => {
        this.touchTimer = null;
        window.removeEventListener('touchmove', this.onTouchMoveGuard);
        this.touchPeeling = true;
        window.addEventListener('touchmove', this.onTouchMoveActive, { passive: false });
        this.recomputeTarget();
      }, this.touchHoldDelayMs);
    }

    onTouchMoveGuard(e) {
      const touch = this.findActiveTouch(e.touches);
      if (!touch) return;
      if (Math.hypot(touch.clientX - this.downX, touch.clientY - this.downY) > this.moveTolerancePx) {
        this.clearTouchTimer();
        window.removeEventListener('touchmove', this.onTouchMoveGuard);
      }
    }

    onTouchMoveActive(e) {
      const touch = this.findActiveTouch(e.touches);
      if (!touch) return;
      e.preventDefault();
      this.targetX = touch.clientX;
      this.targetY = clamp(touch.clientY + this.touchOffsetY, 24, this.vh - 24);
      this.ensureLoop();
    }

    onTouchEnd() { this.cancelTouchPeel(); }

    cancelTouchPeel() {
      this.clearTouchTimer();
      this.detachActiveTouchMove();
      const wasTouching = this.touchPeeling;
      this.touchPeeling = false;
      this.activeTouchId = null;
      if (wasTouching && !this.locked) {
        if (this.audio) this.audio.playReleaseClick(this.panFromX(this.curX));
        this.recomputeTarget();
      }
    }

    detachActiveTouchMove() {
      window.removeEventListener('touchmove', this.onTouchMoveGuard);
      window.removeEventListener('touchmove', this.onTouchMoveActive);
    }

    findActiveTouch(list) {
      for (let i = 0; i < list.length; i++) {
        if (list[i].identifier === this.activeTouchId) return list[i];
      }
      return null;
    }

    recomputeTarget() {
      let nextMode = 'idle';
      if (this.locked || this.altHeld) {
        nextMode = 'global';
        this.targetR = this.globalRadius;
        this.targetIntensity = 1;
      } else if (this.forcePeeling) {
        nextMode = 'localized';
      } else if (this.touchPeeling) {
        nextMode = 'localized';
        this.targetR = this.touchRadius;
        this.targetIntensity = 1;
      } else if (this.holdPeeling || this.shiftPeeling) {
        nextMode = 'localized';
        this.targetR = this.localizedRadius;
        this.targetIntensity = 1;
      } else {
        nextMode = 'idle';
        this.targetR = 0;
        this.targetIntensity = 0;
      }

      this.syncModeAttr(nextMode);

      if (this.reducedMotion) {
        this.curX = this.targetX;
        this.curY = this.targetY;
        this.curR = nextMode === 'idle' ? 0 : this.globalRadius;
        this.curIntensity = nextMode === 'idle' ? 0 : 1;
        this.velR = 0;
        this.writeCssVars();
        if (this.audio) {
          this.audio.updatePeel(nextMode === 'localized' ? this.curIntensity : 0, this.panFromX(this.curX));
        }
        return;
      }
      this.ensureLoop();
    }

    ensureLoop() {
      if (this.rafId !== null || this.destroyed) return;
      this.lastFrameMs = performance.now();
      this.rafId = requestAnimationFrame(this.tick);
    }

    tick(nowMs) {
      this.rafId = null;
      if (this.destroyed) return;

      const dt = Math.min(0.05, Math.max(0.001, (nowMs - this.lastFrameMs) / 1000));
      this.lastFrameMs = nowMs;

      const posAlpha = 1 - Math.exp(-26 * dt);
      this.curX += (this.targetX - this.curX) * posAlpha;
      this.curY += (this.targetY - this.curY) * posAlpha;

      const stiffness = this.targetR > this.curR ? 240 : 320;
      const damping = this.targetR > this.curR ? 26 : 32;
      const accel = (this.targetR - this.curR) * stiffness - this.velR * damping;
      this.velR += accel * dt;
      this.curR = Math.max(0, this.curR + this.velR * dt);

      const intAlpha = 1 - Math.exp(-18 * dt);
      this.curIntensity += (this.targetIntensity - this.curIntensity) * intAlpha;

      this.writeCssVars();

      const peelAudioIntensity = this.mode === 'localized' ? this.curIntensity : 0;
      if (this.audio) this.audio.updatePeel(peelAudioIntensity, this.panFromX(this.curX));

      const settled =
        Math.abs(this.targetR - this.curR) < 0.35 &&
        Math.abs(this.velR) < 0.5 &&
        Math.abs(this.targetX - this.curX) < 0.25 &&
        Math.abs(this.targetY - this.curY) < 0.25 &&
        Math.abs(this.targetIntensity - this.curIntensity) < 0.005;

      if (settled) {
        this.curX = this.targetX;
        this.curY = this.targetY;
        this.curR = this.targetR;
        this.curIntensity = this.targetIntensity;
        this.velR = 0;
        this.writeCssVars();
        if (this.mode !== 'localized' && this.audio) this.audio.updatePeel(0, 0);
        return;
      }

      this.rafId = requestAnimationFrame(this.tick);
    }

    writeCssVars() {
      const s = this.root.style;
      s.setProperty('--xray-x', `${this.curX.toFixed(1)}px`);
      s.setProperty('--xray-y', `${this.curY.toFixed(1)}px`);
      s.setProperty('--xray-r', `${this.curR.toFixed(1)}px`);
      s.setProperty('--xray-intensity', this.curIntensity.toFixed(3));

      const rimVisible = !this.reducedMotion && this.curR > 4 && this.curR < this.globalRadius * 0.55;
      const rimFade = rimVisible
        ? clamp(1 - (this.curR - this.maxForceRadius) / 140, 0, 1) * clamp(this.curR / 40, 0, 1)
        : 0;
      s.setProperty('--xray-rim-opacity', rimFade.toFixed(3));

      if (this.onFrame) {
        this.onFrame(this.curX, this.curY, this.curR, this.panFromX(this.curX));
      }
    }

    syncModeAttr(nextMode) {
      if (this.mode === nextMode && this.root.dataset.xrayMode === nextMode) return;
      this.mode = nextMode;
      this.root.dataset.xrayMode = nextMode;
      this.emitState();
    }

    emitState() {
      if (this.onStateChange) this.onStateChange(this.getState());
    }

    panFromX(clientX) {
      return clamp((clientX / this.vw) * 1.4 - 0.7, -0.7, 0.7);
    }

    isInteractiveTarget(target) {
      if (!(target instanceof Element)) return false;
      return target.closest(this.interactiveSelector) !== null || this.holdsSelectableText(target);
    }

    /** Pressing on text selects it or looks it up, so only empty surfaces peel. */
    holdsSelectableText(target) {
      const style = getComputedStyle(target);
      if ((style.userSelect || style.webkitUserSelect) === 'none') return false;
      return Array.from(target.childNodes).some((node) => node.nodeType === Node.TEXT_NODE && node.data.trim() !== '');
    }

    isTypingTarget(target) {
      return target instanceof Element && target.matches('input, textarea, select, [contenteditable="true"], [contenteditable=""]');
    }

    hasActiveSelection() {
      const sel = window.getSelection();
      return Boolean(sel && sel.type === 'Range' && sel.toString().length > 0);
    }

    clearHoldTimer() { if (this.holdTimer !== null) { clearTimeout(this.holdTimer); this.holdTimer = null; } }
    clearTouchTimer() { if (this.touchTimer !== null) { clearTimeout(this.touchTimer); this.touchTimer = null; } }
    clearTimers() { this.clearHoldTimer(); this.clearTouchTimer(); }
  }

  /* =======================================================================
     3. VIRTUAL FILESYSTEM & APPLICATION STATE
     ======================================================================= */
  const README_MD = [
    '# Two panels. Native macOS speed.',
    '',
    '**Twin Panes** is a file manager for macOS with two folders side by side and a key for everything. It also opens what’s inside your files, from Markdown to raw bytes, in the same window.',
    '',
    '> This page is a **concept** for the next website: a small mock of the app with a made-up disk. Press **Tab** to switch panels, **↑ ↓** to pick a file and **F5** to copy it. **Esc**, then **Tab**, reaches the buttons. On a phone, use the tabs at the top.',
    '',
    '## Why two panels',
    '',
    'The panel you’re in is the source and the other one is the destination. Copying or moving takes one key, with no second window to arrange. If you know Norton Commander, Total Commander or ForkLift, you already know how it works.',
    '',
    '## What it does today',
    '',
    '- **File work from the keyboard**: `F2` Rename, `F5` Copy, `F6` Move, `F7` New Folder and `F8` Trash. Long copies can be paused, name conflicts ask first, and you can undo.',
    '- **Quick View**: `F3` shows the file under your cursor in the other panel. JSON, XML and property lists are laid out and colored, and CSV columns line up.',
    '- **Editing in place**: `F4` opens text and Markdown beside the folder they came from, with a live preview for Markdown.',
    '- **Any file as bytes**: the hex editor opens files of 4 GB and more, reads only the part you see, and saves only what you changed.',
    '- **Very large folders**: rows appear as they load, so folders with 100,000+ files stay responsive.',
    '- **A real Mac app**: built in Swift and AppKit, with tabs, eight themes in light and dark, and the macOS App Sandbox.',
    '',
    '## What’s next',
    '',
    'Dragging files between panels and Finder, a built-in terminal, remote connections, folder compare and sync, batch rename and archives. The [milestones](https://github.com/edudar-dev/twin-panes/milestones) show what’s being worked on.',
    '',
    '## Get it',
    '',
    'Twin Panes is early and changing quickly. There’s no download yet, so for now you build it from source. You need macOS 15 or later, a Mac with Apple silicon, and Xcode 16 or later.'
  ].join('\n');

  const CHANGELOG_MD = [
    '# Twin Panes changelog',
    '',
    '## Unreleased',
    '- **Themes**: Paper, Graphite, Harbor, Ledger, Lichen and Kiln join System and High Contrast.',
    '- **Follow**: watch a log grow in the editor or Quick View, like `tail -f`.',
    '- **App icon**: two panels with a rail between them.'
  ].join('\n');

  // Excerpts of the app's own source.
  const LIMITS_SWIFT = [
    '/// The large-text viewer\'s sizes.',
    'public enum LargeTextLimits {',
    '    /// The most bytes of one line a visual row holds (4 KiB), which bounds the memory of',
    '    /// a shaped row; a longer line continues on further rows.',
    '    public static let segmentByteCount = 4 * 1024',
    '',
    '    /// The distance between the line index\'s checkpoints (64 KiB): what a lookup scans at',
    '    /// most, traded against the table\'s size.',
    '    public static let checkpointByteSpacing = 64 * 1024',
    '}'
  ].join('\n');

  const VTEXT_SWIFT = [
    '// Excerpt',
    '/// Read-only virtualized text surface.',
    '/// It is window-sized, with scrollers for the whole text. Rows can wrap to the viewport,',
    '/// and rows still loading or shaping draw blank.',
    '@MainActor',
    'final class VirtualTextView: NSView {',
    '    /// While set, a resize keeps the end of the text in view.',
    '    var keepsTextEnd = false',
    '    var showsGutter = true { didSet { fitToBounds() } }',
    '    private(set) var viewport: VirtualTextViewport?',
    '}'
  ].join('\n');

  const FKEYS_SWIFT = [
    '// Excerpt',
    '/// The function-key bar along the bottom of the main window: the F-keys that run',
    '/// something for what has focus.',
    '@MainActor',
    'public final class FunctionKeyBar: NSView {',
    '    public static let keyCount = 10',
    '',
    '    private let dispatcher: CommandDispatcher',
    '    private let buttons: [NSButton]',
    '    /// The command each key runs from the current focus.',
    '    private var commands: [Command?] = Array(repeating: nil, count: keyCount)',
    '}'
  ].join('\n');

  const TOKENS_JSON = [
    '{',
    '  "ground": "#10172a",',
    '  "surface": "#161f36",',
    '  "surfaceElevated": "#2a344d",',
    '  "activePaneGinger": "#ff743b",',
    '  "targetPaneIndigo": "#8f9ff7"',
    '}'
  ].join('\n');

  const TWIN_PANES_APP = 'Twin Panes.app';

  const fsRoots = {
    '~/twin-panes.edudar.dev': [
      {
        name: 'architecture', type: 'dir', kind: 'Folder', perms: 'drwxr-xr-x', uti: 'public.folder', size: 128, modified: 'Dec 23 17:02',
        children: [
          { name: 'FunctionKeyBar.swift', type: 'file', kind: 'Swift Source', perms: '-rw-r--r--', uti: 'WorkspaceKit', modified: 'Dec 23 17:01', content: FKEYS_SWIFT },
          { name: 'VirtualTextView.swift', type: 'file', kind: 'Swift Source', perms: '-rw-r--r--', uti: 'TextEditKit', modified: 'Dec 23 16:58', content: VTEXT_SWIFT },
          { name: 'LargeTextLimits.swift', type: 'file', kind: 'Swift Source', perms: '-rw-r--r--', uti: 'TwinPanesCore', modified: 'Dec 23 16:54', content: LIMITS_SWIFT },
          { name: 'ThemeTokens.json', type: 'file', kind: 'JSON', perms: '-rw-r--r--', uti: 'public.json', modified: 'Dec 23 16:50', content: TOKENS_JSON }
        ]
      },
      {
        name: 'assets', type: 'dir', kind: 'Folder', perms: 'drwxr-xr-x', uti: 'public.folder', size: 32, modified: 'Dec 23 16:45',
        children: [
          { name: 'hero.webp', type: 'banner', kind: 'WebP Image', perms: '-rw-r--r--', uti: 'org.webmproject.webp', size: 159340, modified: 'Dec 23 16:45', content: 'The banner. Drop in an image or paste an address to try another.' }
        ]
      },
      {
        name: 'build', type: 'dir', kind: 'Folder', perms: 'drwxr-xr-x', uti: 'public.folder', size: 96, modified: 'Dec 23 17:05',
        children: [
          { name: TWIN_PANES_APP, type: 'app', kind: 'Application', perms: 'drwxr-xr-x', uti: 'com.apple.application-bundle', size: 21500000, modified: 'Dec 23 17:05', content: 'A stand-in for the app you build from source. Copy it to /Applications with F5.' }
        ]
      },
      { name: 'README.md', type: 'file', kind: 'Markdown', perms: '-rw-r--r--', uti: 'net.daringfireball.markdown', modified: 'Dec 23 17:10', content: README_MD },
      { name: 'CHANGELOG.md', type: 'file', kind: 'Markdown', perms: '-rw-r--r--', uti: 'net.daringfireball.markdown', modified: 'Dec 23 17:08', content: CHANGELOG_MD }
    ],
    '/Applications': [
      {
        name: 'Utilities', type: 'dir', kind: 'Folder', perms: 'drwxr-xr-x', uti: 'public.folder', size: 64, modified: 'Dec 10 09:00',
        children: [
          { name: 'Activity Monitor.app', type: 'app', kind: 'Application', perms: 'drwxr-xr-x', uti: 'com.apple.application-bundle', size: 12400000, modified: 'Dec 10 09:00', content: 'macOS Activity Monitor' }
        ]
      },
      { name: 'Safari.app', type: 'app', kind: 'Application', perms: 'drwxr-xr-x', uti: 'com.apple.application-bundle', size: 18400000, modified: 'Dec 10 09:00', content: 'Apple Safari' },
      { name: 'Terminal.app', type: 'app', kind: 'Application', perms: 'drwxr-xr-x', uti: 'com.apple.application-bundle', size: 9200000, modified: 'Dec 10 09:00', content: 'macOS Terminal' },
      { name: 'Xcode.app', type: 'app', kind: 'Application', perms: 'drwxr-xr-x', uti: 'com.apple.application-bundle', size: 3200000000, modified: 'Dec 18 11:20', content: 'Apple Xcode IDE' }
    ]
  };

  const textByteCount = (text) => new Blob([text]).size;

  /** Gives every text file the size of its text. */
  function measureTextFiles(items) {
    items.forEach((item) => {
      if (item.type === 'file') item.size = textByteCount(item.content);
      if (item.children) measureTextFiles(item.children);
    });
  }
  Object.values(fsRoots).forEach(measureTextFiles);

  const state = {
    leftPath: ['~/twin-panes.edudar.dev'],
    leftSelected: 'README.md',
    rightPath: ['/Applications'],
    rightSelected: 'Safari.app',
    rightMode: 'preview', // 'preview' | 'hex' | 'edit' | 'dual'
    activePane: 'left',   // 'left' | 'right'
    editSidePreview: true,
    customBannerUrl: null,
    hexCursor: 0,
    splitPct: 50,
    promptMode: null
  };

  /* =======================================================================
     4. DOM REFERENCES & INSTANTIATION OF AUDIO + X-RAY
     ======================================================================= */
  const rootEl = document.documentElement;
  const bodyEl = document.body;
  const uiTopbar = document.getElementById('ui-topbar');
  const uiBottombar = document.getElementById('ui-bottombar');
  const workspace = document.getElementById('workspace');
  const leftPane = document.getElementById('left-pane');
  const rightPane = document.getElementById('right-pane');
  const divider = document.getElementById('divider');
  const dividerLabel = document.getElementById('divider-label');
  const topDialVal = document.getElementById('top-dial-val');

  const leftBreadcrumbs = document.getElementById('left-breadcrumbs');
  const leftFocusPill = document.getElementById('left-focus-pill');
  const leftTbody = document.getElementById('left-tbody');
  const leftFooterLeft = document.getElementById('left-footer-left');

  const rightHeader = document.getElementById('right-header');
  const rightBody = document.getElementById('right-body');

  const modeBtns = document.querySelectorAll('[data-mode]');
  const dialPresetBtns = document.querySelectorAll('.dial-preset');
  const mobileSlider = document.getElementById('mobile-dial-slider');
  const mobTabFiles = document.getElementById('mob-tab-files');
  const mobTabRight = document.getElementById('mob-tab-right');
  const mobTabApps = document.getElementById('mob-tab-apps');

  const audioToggleBtn = document.getElementById('audio-toggle');
  const audioSavedDot = document.getElementById('audio-saved-dot');
  const xrayToggleBtn = document.getElementById('xray-toggle');

  // Blueprint overlay boxes
  const bpTopbar = document.getElementById('bp-topbar');
  const bpTopbarDim = document.getElementById('bp-topbar-dim');
  const bpLeft = document.getElementById('bp-left');
  const bpLeftDim = document.getElementById('bp-left-dim');
  const bpDivider = document.getElementById('bp-divider');
  const bpDividerLbl = document.getElementById('bp-divider-lbl');
  const bpRight = document.getElementById('bp-right');
  const bpRightLbl = document.getElementById('bp-right-lbl');
  const bpRightDim = document.getElementById('bp-right-dim');
  const bpBottom = document.getElementById('bp-bottom');
  const bpBottomDim = document.getElementById('bp-bottom-dim');
  const bpBannerSlot = document.getElementById('bp-banner-slot');

  const hudMode = document.getElementById('hud-mode');
  const hudPos = document.getElementById('hud-pos');
  const hudRad = document.getElementById('hud-rad');

  const installModal = document.getElementById('install-modal');
  const installCelebration = document.getElementById('install-celebration');
  const promptModal = document.getElementById('prompt-modal');
  const promptTitle = document.getElementById('prompt-title');
  const promptHint = document.getElementById('prompt-hint');
  const promptInput = document.getElementById('prompt-input');
  const promptSubmit = document.getElementById('prompt-submit');
  const promptForm = document.getElementById('prompt-form');
  const toastContainer = document.getElementById('toast-container');

  const audio = new BinauralAudioEngine();
  if (audio.getSavedPreference()) {
    audioSavedDot.classList.add('visible');
  }

  const xray = new XRayController({
    audio,
    onStateChange(snap) {
      xrayToggleBtn.setAttribute('aria-pressed', String(snap.locked));
      audioToggleBtn.setAttribute('aria-pressed', String(snap.audioEnabled));
      if (snap.audioEnabled) audioSavedDot.classList.remove('visible');
      hudMode.textContent = snap.locked ? 'LOCKED (GLOBAL)' : snap.mode.toUpperCase();
    },
    onFrame(x, y, r, pan) {
      hudPos.textContent = `${Math.round(x)}, ${Math.round(y)} · ${pan >= 0 ? '+' : ''}${pan.toFixed(2)}`;
      hudRad.textContent = `R: ${r.toFixed(1)}px`;
    }
  });

  /* =======================================================================
     5. ZERO-REFLOW 1:1 BLUEPRINT LAYOUT SYNC (ONLY ON LAYOUT EVENTS)
     ======================================================================= */
  /** Outlines a part of the window, unless it's hidden, as one pane is on a phone. */
  function placeBpBox(el, rect) {
    el.hidden = rect.width === 0;
    el.style.left = rect.left + 'px';
    el.style.top = rect.top + 'px';
    el.style.width = rect.width + 'px';
    el.style.height = rect.height + 'px';
  }

  /** The app's own view for what the right pane shows. */
  function rightViewName() {
    if (state.rightMode === 'hex') return 'HexViewKit.HexView';
    if (state.rightMode === 'dual') return 'BrowserKit.FileListTableView';
    const item = getSelectedItem('left');
    const isMarkdown = Boolean(item && item.name.endsWith('.md'));
    if (state.rightMode === 'edit') return isMarkdown ? 'TextEditKit.MarkdownModeViewController' : 'TextEditKit.TextModeViewController';
    if (item && item.name === 'README.md') return 'TextEditKit.MarkdownPreviewView';
    return item && item.type === 'file' ? 'TextEditKit.VirtualTextView' : 'BrowserKit.QuickViewViewController';
  }

  function syncBlueprintGeometry() {
    const topR = uiTopbar.getBoundingClientRect();
    const leftR = leftPane.getBoundingClientRect();
    const divR = divider.getBoundingClientRect();
    const rightR = rightPane.getBoundingClientRect();
    const botR = uiBottombar.getBoundingClientRect();

    placeBpBox(bpTopbar, topR);
    bpTopbarDim.textContent = `${Math.round(topR.width)}×${Math.round(topR.height)}px`;

    placeBpBox(bpLeft, leftR);
    bpLeftDim.textContent = `${Math.round(leftR.width)}×${Math.round(leftR.height)}px`;

    placeBpBox(bpDivider, divR);
    bpDividerLbl.textContent = `NSSplitView · ${Math.round(state.splitPct)}%`;

    placeBpBox(bpRight, rightR);
    bpRightLbl.textContent = rightViewName();
    bpRightDim.textContent = `${Math.round(rightR.width)}×${Math.round(rightR.height)}px`;

    placeBpBox(bpBottom, botR);
    bpBottomDim.textContent = `${Math.round(botR.width)}×${Math.round(botR.height)}px`;

    const bannerEl = rightBody.querySelector('.banner-frame');
    // The outlines trace the website's artwork, so they don't fit another picture.
    if (bannerEl && !state.customBannerUrl) {
      const bR = bannerEl.getBoundingClientRect();
      if (bR.width > 10 && bR.height > 10 && bR.bottom > rightR.top && bR.top < rightR.bottom) {
        placeBpBox(bpBannerSlot, bR);
        bpBannerSlot.classList.add('visible');
      } else {
        bpBannerSlot.classList.remove('visible');
      }
    } else {
      bpBannerSlot.classList.remove('visible');
    }
  }

  /* =======================================================================
     6. FILESYSTEM & FORMATTING HELPERS
     ======================================================================= */
  function getDirItems(pathArr) {
    let items = fsRoots[pathArr[0]] || [];
    for (let i = 1; i < pathArr.length; i++) {
      const dir = items.find((x) => x.name === pathArr[i] && x.type === 'dir');
      if (!dir) return [];
      items = dir.children;
    }
    return items;
  }

  const PARENT_ROW = { name: '..', type: 'dir', kind: 'Parent', perms: 'drwxr-xr-x', uti: 'public.folder', size: 0, modified: '—' };

  function getSelectedItem(side) {
    const pathArr = side === 'left' ? state.leftPath : state.rightPath;
    const selName = side === 'left' ? state.leftSelected : state.rightSelected;
    const items = getDirItems(pathArr);
    if (selName === '..') return { ...PARENT_ROW, children: getDirItems(pathArr.slice(0, -1)) };
    return items.find((x) => x.name === selName) || items[0] || null;
  }

  function formatSize(bytes, type) {
    if (type === 'dir') return '—';
    if (bytes < 1024) return bytes + ' B';
    if (bytes < 1024 * 1024) return (bytes / 1024).toFixed(1) + ' KB';
    if (bytes < 1024 * 1024 * 1024) return (bytes / (1024 * 1024)).toFixed(1) + ' MB';
    return (bytes / (1024 * 1024 * 1024)).toFixed(1) + ' GB';
  }

  function escapeHtml(str) {
    return String(str)
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;');
  }

  function getFileIconSvg(item) {
    if (item.name === '..') return '<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="#9aa7c7" stroke-width="2"><path d="M15 18l-6-6 6-6"/></svg>';
    if (item.type === 'dir') return '<svg width="14" height="14" viewBox="0 0 24 24" fill="rgba(143,159,247,0.22)" stroke="#8f9ff7" stroke-width="1.8"><path d="M3 7a2 2 0 012-2h4l2 2h8a2 2 0 012 2v8a2 2 0 01-2 2H5a2 2 0 01-2-2V7z"/></svg>';
    if (item.type === 'app') return '<svg width="14" height="14" viewBox="0 0 24 24" fill="rgba(255,116,59,0.22)" stroke="#ff743b" stroke-width="1.8"><rect x="3" y="3" width="18" height="18" rx="4"/><line x1="12" y1="3" x2="12" y2="21"/></svg>';
    if (item.type === 'banner') return '<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="#ff9c6e" stroke-width="1.8"><rect x="3" y="4" width="18" height="16" rx="2"/><path d="M4 17l5-5 4 4 4-6 3 4"/></svg>';
    if (item.name.endsWith('.swift')) return '<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="#ff743b" stroke-width="1.8"><path d="M16 18l6-6-6-6M8 6l-6 6 6 6"/></svg>';
    return '<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="#9aa7c7" stroke-width="1.8"><path d="M14 2H6a2 2 0 00-2 2v16a2 2 0 002 2h12a2 2 0 002-2V8z"/><polyline points="14 2 14 8 20 8"/></svg>';
  }

  /* =======================================================================
     7. BANNER
     ======================================================================= */
  /** The current website's artwork, shared with it. */
  const BANNER_URL = '/hero.webp';
  const BANNER_ALT = 'Pixel art: an orange cat walks a mountain path at dusk while a dark cat watches the sunset from a rock';

  function buildBannerHtml() {
    const [url, alt] = state.customBannerUrl ? [state.customBannerUrl, 'Your banner'] : [BANNER_URL, BANNER_ALT];
    return `<div class="banner-frame"><img class="banner-img" src="${escapeHtml(url)}" alt="${alt}" /></div>`;
  }

  /* =======================================================================
     8. DIRECTORY TABLE & RIGHT PANE RENDERERS
     ======================================================================= */
  function renderFileList(side, crumbsEl, tbodyEl, footerLeftEl) {
    const pathArr = side === 'left' ? state.leftPath : state.rightPath;
    const selName = side === 'left' ? state.leftSelected : state.rightSelected;
    const items = getDirItems(pathArr);

    crumbsEl.innerHTML = '';
    pathArr.forEach((seg, idx) => {
      if (idx > 0) {
        const sep = document.createElement('span');
        sep.className = 'crumb-sep';
        sep.textContent = '/';
        crumbsEl.appendChild(sep);
      }
      const btn = document.createElement('button');
      btn.className = 'crumb' + (idx === pathArr.length - 1 ? ' current' : '');
      btn.textContent = seg;
      btn.addEventListener('click', () => {
        const nextPath = pathArr.slice(0, idx + 1);
        const nextList = getDirItems(nextPath);
        if (side === 'left') {
          state.leftPath = nextPath;
          state.leftSelected = nextList[0] ? nextList[0].name : null;
        } else {
          state.rightPath = nextPath;
          state.rightSelected = nextList[0] ? nextList[0].name : null;
        }
        setActivePane(side, false);
        audio.playPaneTick(side);
        renderAll();
      });
      crumbsEl.appendChild(btn);
    });

    const sorted = items.slice().sort((a, b) => {
      if (a.type === 'dir' && b.type !== 'dir') return -1;
      if (a.type !== 'dir' && b.type === 'dir') return 1;
      return a.name.localeCompare(b.name);
    });

    const rows = [];
    if (pathArr.length > 1) {
      rows.push(PARENT_ROW);
    }
    rows.push(...sorted);

    tbodyEl.innerHTML = '';
    rows.forEach((item) => {
      const tr = document.createElement('tr');
      tr.className = 'file-row' + (item.name === selName ? ' selected' : '');
      tr.dataset.name = item.name;

      const nameClass = item.type === 'dir' ? 'col-name is-dir' : 'col-name';
      const displayName = item.type === 'dir' && item.name !== '..' ? item.name + '/' : item.name;

      tr.innerHTML =
        `<td><div class="${nameClass}">${getFileIconSvg(item)}<span>${escapeHtml(displayName)}</span></div></td>` +
        `<td class="col-perms">${escapeHtml(item.perms || '-rw-r--r--')}</td>` +
        `<td class="col-uti">${escapeHtml(item.uti || 'public.data')}</td>` +
        `<td class="col-kind">${escapeHtml(item.kind || 'File')}</td>` +
        `<td class="col-size">${formatSize(item.size || 0, item.type)}</td>` +
        `<td class="col-mod">${escapeHtml(item.modified || '—')}</td>`;

      tr.addEventListener('click', () => {
        setActivePane(side, false);
        if (side === 'left') state.leftSelected = item.name;
        else state.rightSelected = item.name;
        state.hexCursor = 0;
        audio.playPaneTick(side);
        renderAll();
      });

      tr.addEventListener('dblclick', () => {
        setActivePane(side, false);
        if (side === 'left') state.leftSelected = item.name;
        else state.rightSelected = item.name;
        activateSelectedRow(side);
      });

      tbodyEl.appendChild(tr);
    });

    if (footerLeftEl) {
      const sel = getSelectedItem(side);
      const selInfo = sel ? ` · ${sel.name} (${formatSize(sel.size || 0, sel.type)})` : '';
      footerLeftEl.textContent = `${items.length} ${items.length === 1 ? 'item' : 'items'}${selInfo}`;
    }
  }

  function activateSelectedRow(side) {
    const pathArr = side === 'left' ? state.leftPath : state.rightPath;
    const selName = side === 'left' ? state.leftSelected : state.rightSelected;
    if (selName === '..') {
      if (pathArr.length > 1) {
        pathArr.pop();
        const list = getDirItems(pathArr);
        if (side === 'left') state.leftSelected = list[0] ? list[0].name : null;
        else state.rightSelected = list[0] ? list[0].name : null;
        audio.playPaneTick(side);
        renderAll();
      }
      return;
    }
    const item = getSelectedItem(side);
    if (!item) return;
    if (item.type === 'dir') {
      pathArr.push(item.name);
      const children = getDirItems(pathArr);
      if (side === 'left') state.leftSelected = children[0] ? children[0].name : '..';
      else state.rightSelected = children[0] ? children[0].name : '..';
      audio.playPaneTick(side);
      renderAll();
    } else {
      if (state.rightMode === 'dual') setRightMode('preview');
      if (isNarrow()) showMobileTab('right');
    }
  }

  function renderInlineMd(text) {
    return escapeHtml(text)
      .replace(/`([^`]+)`/g, '<code>$1</code>')
      .replace(/\*\*([^*]+)\*\*/g, '<strong>$1</strong>')
      .replace(/(^|[^*])\*([^*]+)\*(?!\*)/g, '$1<em>$2</em>')
      .replace(/\[([^\]]+)\]\((https:\/\/[^\s)]+)\)/g, '<a href="$2">$1</a>');
  }

  function renderMarkdown(md) {
    const lines = String(md || '').replace(/\r\n/g, '\n').split('\n');
    const out = [];
    let i = 0;
    while (i < lines.length) {
      const line = lines[i];
      if (!line.trim()) { i++; continue; }
      const h = line.match(/^(#{1,3})\s+(.*)$/);
      if (h) { out.push(`<h${h[1].length}>${renderInlineMd(h[2])}</h${h[1].length}>`); i++; continue; }
      if (line.trim().startsWith('>')) {
        const q = [];
        while (i < lines.length && lines[i].trim().startsWith('>')) q.push(lines[i++].replace(/^\s*>\s?/, ''));
        out.push(`<blockquote>${renderInlineMd(q.join(' '))}</blockquote>`);
        continue;
      }
      if (/^\s*[-*]\s+/.test(line)) {
        const li = [];
        while (i < lines.length && /^\s*[-*]\s+/.test(lines[i])) li.push(lines[i++].replace(/^\s*[-*]\s+/, ''));
        out.push(`<ul>${li.map((it) => `<li>${renderInlineMd(it)}</li>`).join('')}</ul>`);
        continue;
      }
      const p = [];
      while (i < lines.length && lines[i].trim() && !/^(#{1,3}\s|>|\s*[-*]\s)/.test(lines[i])) p.push(lines[i++]);
      out.push(`<p>${renderInlineMd(p.join(' '))}</p>`);
    }
    return out.join('\n');
  }

  // One alternative per color, tried together so that no match lands inside another's markup.
  const TOKENS = /(?<com>\/\/.*$)|(?<str>"(?:[^"\\\n]|\\.)*")|\b(?:(?<kw>import|public|private|final|class|enum|struct|func|let|var|return|static|true|false|nil)|(?<type>NSView|NSButton|Command|CommandDispatcher|FunctionKeyBar|LargeTextLimits|VirtualTextView|VirtualTextViewport)|(?<num>\d+(?:[._]\d+)*))\b/gm;

  function highlightCode(src) {
    let html = '', end = 0;
    for (const match of src.matchAll(TOKENS)) {
      const [kind] = Object.entries(match.groups).find(([, text]) => text !== undefined);
      html += `${escapeHtml(src.slice(end, match.index))}<span class="tok-${kind}">${escapeHtml(match[0])}</span>`;
      end = match.index + match[0].length;
    }
    return html + escapeHtml(src.slice(end));
  }

  function getBytesForItem(item) {
    if (!item) return new Uint8Array([0]);
    if (item.type === 'app') {
      const hdr = [0xCF, 0xFA, 0xED, 0xFE, 0x0C, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x02, 0x00, 0x00, 0x00];
      const txt = `MOCK BYTES :: ${item.name}`;
      const out = new Uint8Array(hdr.length + txt.length);
      out.set(hdr, 0);
      for (let i = 0; i < txt.length; i++) out[hdr.length + i] = txt.charCodeAt(i);
      return out;
    }
    const str = item.content || item.name || '';
    const bytes = new Uint8Array(Math.min(str.length, 384));
    for (let j = 0; j < bytes.length; j++) bytes[j] = str.charCodeAt(j) & 0xFF;
    return bytes;
  }

  function renderHexView(item) {
    const bytes = getBytesForItem(item);
    if (state.hexCursor >= bytes.length) state.hexCursor = 0;

    rightHeader.innerHTML =
      `<div class="breadcrumbs"><span class="crumb current">HexView</span><span class="crumb-sep">·</span><span>${item ? escapeHtml(item.name) : 'None'}</span></div>` +
      `<span class="focus-pill"><span class="focus-dot"></span>${state.activePane === 'right' ? 'ACTIVE' : 'TARGET'}</span>`;

    let rowsHtml = '';
    for (let off = 0; off < bytes.length; off += 16) {
      const offHex = off.toString(16).padStart(8, '0').toUpperCase();
      let hexCells = '', asciiCells = '';
      for (let c = 0; c < 16; c++) {
        const idx = off + c;
        if (idx < bytes.length) {
          const b = bytes[idx];
          const selCls = idx === state.hexCursor ? ' sel' : '';
          const gapCls = c === 7 ? ' gap' : '';
          hexCells += `<span class="hex-byte${selCls}${gapCls}" data-idx="${idx}">${b.toString(16).padStart(2, '0').toUpperCase()}</span>`;
          const ch = (b >= 32 && b <= 126) ? escapeHtml(String.fromCharCode(b)) : '·';
          asciiCells += `<span class="hex-ch${selCls}" data-idx="${idx}">${ch}</span>`;
        } else {
          hexCells += '<span class="hex-byte" style="opacity:0.15;">  </span>';
        }
      }
      rowsHtml += `<div class="hex-row"><span class="hex-off">${offHex}</span><span class="hex-bytes">${hexCells}</span><span class="hex-ascii">${asciiCells}</span></div>`;
    }

    const b0 = bytes[state.hexCursor] || 0;
    const i8 = b0 > 127 ? b0 - 256 : b0;
    const utf8 = (b0 >= 32 && b0 <= 126) ? `'${escapeHtml(String.fromCharCode(b0))}'` : 'non-printable';

    rightBody.innerHTML =
      `<div class="hex-wrap">` +
      `  <div class="hex-scroll" id="hex-grid">${rowsHtml}</div>` +
      `  <div class="hex-inspector">` +
      `    <div class="hex-insp-cell"><div class="hex-insp-lbl">OFFSET</div><div class="hex-insp-val">0x${state.hexCursor.toString(16).padStart(4, '0').toUpperCase()}</div></div>` +
      `    <div class="hex-insp-cell"><div class="hex-insp-lbl">HEX</div><div class="hex-insp-val">0x${b0.toString(16).padStart(2, '0').toUpperCase()}</div></div>` +
      `    <div class="hex-insp-cell"><div class="hex-insp-lbl">UINT8</div><div class="hex-insp-val">${b0}</div></div>` +
      `    <div class="hex-insp-cell"><div class="hex-insp-lbl">INT8</div><div class="hex-insp-val">${i8}</div></div>` +
      `    <div class="hex-insp-cell"><div class="hex-insp-lbl">BINARY</div><div class="hex-insp-val">${b0.toString(2).padStart(8, '0')}</div></div>` +
      `    <div class="hex-insp-cell"><div class="hex-insp-lbl">UTF-8 CHAR</div><div class="hex-insp-val">${utf8}</div></div>` +
      `  </div>` +
      `</div>`;

    document.getElementById('hex-grid').addEventListener('click', (e) => {
      const target = e.target.closest('[data-idx]');
      if (!target) return;
      state.hexCursor = Number(target.dataset.idx);
      audio.playPaneTick('right');
      renderHexView(item);
    });
  }

  let editorWidthObserver = new ResizeObserver(() => {});

  function renderRightPane() {
    editorWidthObserver.disconnect();
    const item = getSelectedItem('left');
    const rightRole = state.activePane === 'right' ? 'ACTIVE' : 'TARGET';

    if (state.rightMode === 'dual') {
      rightHeader.innerHTML =
        `<div class="breadcrumbs" id="right-breadcrumbs"></div>` +
        `<span class="focus-pill"><span class="focus-dot"></span>${rightRole}</span>`;
      rightBody.innerHTML =
        `<div class="file-list-wrap">` +
        `  <table class="file-table" aria-label="Right directory listing">` +
        `    <thead><tr><th>Name</th><th class="col-perms">Perms</th><th class="col-uti">Module / UTI</th><th class="col-kind">Kind</th><th class="col-size" style="text-align:right;">Size</th><th class="col-mod">Modified</th></tr></thead>` +
        `    <tbody id="right-tbody"></tbody>` +
        `  </table>` +
        `</div>` +
        `<div class="pane-footer"><span id="right-footer-left">0 items</span><span>/Applications · F5 Copy</span></div>`;
      renderFileList('right', document.getElementById('right-breadcrumbs'), document.getElementById('right-tbody'), document.getElementById('right-footer-left'));
      syncBlueprintGeometry();
      return;
    }

    if (state.rightMode === 'hex') {
      renderHexView(item);
      syncBlueprintGeometry();
      return;
    }

    if (state.rightMode === 'edit') {
      const isEditable = item && item.type === 'file';
      const isMd = isEditable && item.name.endsWith('.md');

      rightHeader.innerHTML =
        `<div class="breadcrumbs"><span class="crumb current">TextEditKit</span><span class="crumb-sep">·</span><span>${item ? escapeHtml(item.name) : 'No file'}</span></div>` +
        `<div style="display:flex;align-items:center;gap:6px;">` +
        (isMd ? `<button class="btn-secondary" id="btn-toggle-live-md" style="padding:2px 8px;font-size:11px;">${state.editSidePreview ? 'Hide' : 'Show'} Split Preview</button>` : '') +
        `<button class="btn-secondary" id="btn-back-preview" style="padding:2px 8px;font-size:11px;">Done (F3)</button>` +
        `</div>`;

      if (!isEditable) {
        rightBody.innerHTML =
          `<div style="padding:36px;color:var(--text-muted);text-align:center;">` +
          `  <p style="margin-bottom:10px;">Select a Markdown, Swift, JSON, or text file in the left panel to edit in <strong>TextEditKit</strong>.</p>` +
          `  <button class="btn-secondary" id="btn-edit-readme">Edit README.md</button>` +
          `</div>`;
        const eb = document.getElementById('btn-edit-readme');
        if (eb) eb.addEventListener('click', () => {
          state.leftPath = ['~/twin-panes.edudar.dev'];
          state.leftSelected = 'README.md';
          renderAll();
        });
      } else {
        rightBody.innerHTML =
          `<div class="editor-wrap"><div class="editor-split">` +
          `  <div class="editor-pane">` +
          `    <div class="editor-gutter" id="edit-gutter" aria-hidden="true"></div>` +
          `    <div class="editor-measure" id="edit-measure" aria-hidden="true"></div>` +
          `    <textarea class="editor-textarea" id="edit-textarea" spellcheck="false" aria-label="TextEditKit Editor"></textarea>` +
          `  </div>` +
          (isMd && state.editSidePreview ? `<div class="editor-live-preview md-view" id="edit-live-md"></div>` : '') +
          `</div></div>`;

        const ta = document.getElementById('edit-textarea');
        const gutter = document.getElementById('edit-gutter');
        const liveMd = document.getElementById('edit-live-md');
        ta.value = item.content || '';

        const measure = document.getElementById('edit-measure');
        const numberLines = () => {
          measure.style.width = ta.clientWidth + 'px';
          measure.replaceChildren(...ta.value.split('\n').map((line) => {
            const block = document.createElement('div');
            block.textContent = line || ' ';
            return block;
          }));
          const heights = Array.from(measure.children, (block) => block.getBoundingClientRect().height);
          gutter.replaceChildren(...heights.map((height, index) => {
            const number = document.createElement('div');
            number.style.height = height + 'px';
            number.textContent = index + 1;
            return number;
          }));
          gutter.scrollTop = ta.scrollTop;
        };

        const syncEditor = () => {
          item.content = ta.value;
          item.size = textByteCount(ta.value);
          item.modified = 'Just now';
          numberLines();
          if (liveMd) liveMd.innerHTML = renderMarkdown(ta.value);
          renderFileList('left', leftBreadcrumbs, leftTbody, leftFooterLeft);
        };
        if (liveMd) liveMd.innerHTML = renderMarkdown(ta.value);
        // Runs once on start, and again whenever the divider or the window changes the wrapping.
        editorWidthObserver.disconnect();
        editorWidthObserver = new ResizeObserver(numberLines);
        editorWidthObserver.observe(ta);
        ta.addEventListener('input', syncEditor);
        ta.addEventListener('scroll', () => { gutter.scrollTop = ta.scrollTop; });
        ta.addEventListener('focus', () => setActivePane('right', false));
      }

      const bp = document.getElementById('btn-back-preview');
      if (bp) bp.addEventListener('click', () => setRightMode('preview'));
      const tm = document.getElementById('btn-toggle-live-md');
      if (tm) tm.addEventListener('click', () => { state.editSidePreview = !state.editSidePreview; renderRightPane(); });
      syncBlueprintGeometry();
      return;
    }

    // PREVIEW MODE (F3)
    if (!item || item.type === 'dir') {
      rightHeader.innerHTML =
        `<div class="breadcrumbs"><span class="crumb current">Quick View</span><span class="crumb-sep">·</span><span>${item ? escapeHtml(item.name) + '/' : ''}</span></div>` +
        `<span class="focus-pill"><span class="focus-dot"></span>${rightRole}</span>`;
      const cnt = item && item.children ? item.children.length : 0;
      rightBody.innerHTML =
        `<div class="right-scroll"><div class="preview-container">` +
        `  <div class="card">` +
        `    <div class="card-eyebrow"><span>DIRECTORY</span><span>${item ? item.perms : ''}</span></div>` +
        `    <h2 style="font-size:18px;margin-bottom:6px;">${item ? escapeHtml(item.name) + '/' : ''}</h2>` +
        `    <p style="color:var(--text-muted);margin-bottom:14px;">Contains ${cnt} items. Press Enter or double-click to open.</p>` +
        `    <button class="btn-primary" id="btn-enter-dir">Open ${item ? escapeHtml(item.name) + '/' : ''}</button>` +
        `  </div>` +
        `</div></div>`;
      const ed = document.getElementById('btn-enter-dir');
      if (ed) ed.addEventListener('click', () => activateSelectedRow('left'));
      syncBlueprintGeometry();
      return;
    }

    if (item.name === 'README.md') {
      rightHeader.innerHTML =
        `<div class="breadcrumbs"><span class="crumb current">MarkdownPreviewView</span><span class="crumb-sep">·</span><span>README.md</span></div>` +
        `<div style="display:flex;align-items:center;gap:6px;">` +
        `  <button class="btn-secondary" id="btn-quick-edit" style="padding:2px 8px;font-size:11px;">Edit (F4)</button>` +
        `  <span class="focus-pill"><span class="focus-dot"></span>${rightRole}</span>` +
        `</div>`;

      rightBody.innerHTML =
        `<div class="right-scroll" id="preview-scroll"><div class="preview-container">` +
           buildBannerHtml() +
        `  <article class="md-view">${renderMarkdown(item.content)}</article>` +
        `  <div class="hero-cta-strip">` +
        `    <button class="btn-primary" id="btn-hero-dl" data-download-guard="true">Build it from source</button>` +
        `    <button class="btn-secondary" id="btn-hero-hex">Inspect Bytes (Hex)</button>` +
        `    <button class="btn-secondary" id="btn-hero-dual">Open Dual Dir (⌘2)</button>` +
        `  </div>` +
        `  <div class="adaptive-grid">` +
        `    <div class="card card-craft">` +
        `      <div class="card-eyebrow"><span>CRAFT · ACTIVE GINGER</span><span class="js-craft-pct">50%</span></div>` +
        `      <h3 style="font-size:14.5px;margin-bottom:6px;color:var(--text-primary);">Drag the divider</h3>` +
        `      <p style="font-size:12.5px;color:var(--text-muted);line-height:1.6;">Left for a calm list of names, right for permissions, types and dates. On this page, ginger marks the panel you’re in and indigo the other one.</p>` +
        `    </div>` +
        `    <div class="card card-systems">` +
        `      <div class="card-eyebrow"><span>SYSTEMS · TARGET INDIGO</span><span class="js-sys-pct">50%</span></div>` +
        `      <div class="metric-row">` +
        `        <div class="metric-box"><div class="metric-label">LINE INDEX STEP</div><div class="metric-val">64 KiB</div></div>` +
        `        <div class="metric-box"><div class="metric-label">LONGEST ROW</div><div class="metric-val">4 KiB</div></div>` +
        `        <div class="metric-box"><div class="metric-label">HEX FILES</div><div class="metric-val">4 GB+</div></div>` +
        `        <div class="metric-box"><div class="metric-label">MEMORY</div><div class="metric-val">tens of MB</div></div>` +
        `      </div>` +
        `    </div>` +
        `  </div>` +
        `  <div class="hint-bar">` +
        `    <span><strong>X-Ray Easter Egg:</strong> Hold <code>⌥ Option</code> (double-tap to lock), <code>Shift+Hover</code>, or press-and-hold any calm surface to peel into the 1:1 architectural blueprint.</span>` +
        `  </div>` +
        `</div></div>`;

      document.getElementById('btn-quick-edit').addEventListener('click', () => setRightMode('edit'));
      document.getElementById('btn-hero-dl').addEventListener('click', () => openInstallModal(false));
      document.getElementById('btn-hero-hex').addEventListener('click', () => setRightMode('hex'));
      document.getElementById('btn-hero-dual').addEventListener('click', () => setRightMode('dual'));
      document.getElementById('preview-scroll').addEventListener('scroll', syncBlueprintGeometry, { passive: true });
      updateDialReadouts();
      syncBlueprintGeometry();
      return;
    }

    if (item.type === 'banner') {
      rightHeader.innerHTML =
        `<div class="breadcrumbs"><span class="crumb current">Banner Asset</span><span class="crumb-sep">·</span><span>${escapeHtml(item.name)}</span></div>` +
        `<span class="focus-pill"><span class="focus-dot"></span>${rightRole}</span>`;

      rightBody.innerHTML =
        `<div class="right-scroll" id="preview-scroll"><div class="preview-container">` +
           buildBannerHtml() +
        `  <div class="card" style="margin-bottom:14px;">` +
        `    <div class="card-eyebrow"><span>USE LIVE BANNER URL / DROP IMAGE</span><span>SWAPS BANNER EVERYWHERE</span></div>` +
        `    <div class="drop-zone" id="banner-drop-zone">` +
        `      <p style="font-size:12px;color:var(--text-muted);">Drag &amp; drop a local PNG/SVG/JPG here, or paste your live banner URL from <code>twin-panes.edudar.dev</code>:</p>` +
        `      <div style="display:flex;gap:8px;flex-wrap:wrap;">` +
        `        <input type="url" id="banner-url-input" placeholder="https://twin-panes.edudar.dev/hero.webp" value="${escapeHtml(state.customBannerUrl || '')}" style="flex:1;min-width:200px;padding:7px 10px;border-radius:7px;background:var(--bg-surface);border:1px solid var(--border-strong);font-family:var(--font-mono);font-size:12px;outline:none;" />` +
        `        <button class="btn-primary" id="btn-apply-banner">Load URL</button>` +
        `        ${state.customBannerUrl ? '<button class="btn-secondary" id="btn-reset-banner">Reset Default</button>' : ''}` +
        `      </div>` +
        `    </div>` +
        `  </div>` +
        `  <div class="card">` +
        `    <div class="card-eyebrow"><span>COLORS</span><span>THIS PAGE</span></div>` +
        `    <div class="mono" style="display:grid;grid-template-columns:repeat(auto-fit,minmax(130px,1fr));gap:10px;margin-top:8px;font-size:11px;">` +
        `      <div style="display:flex;align-items:center;gap:8px;"><span style="width:18px;height:18px;border-radius:4px;background:#10172a;border:1px solid var(--border-strong);"></span>#10172a Ground</div>` +
        `      <div style="display:flex;align-items:center;gap:8px;"><span style="width:18px;height:18px;border-radius:4px;background:#2a344d;border:1px solid var(--border-strong);"></span>#2a344d Elevated</div>` +
        `      <div style="display:flex;align-items:center;gap:8px;"><span style="width:18px;height:18px;border-radius:4px;background:#ff743b;"></span>#ff743b Active</div>` +
        `      <div style="display:flex;align-items:center;gap:8px;"><span style="width:18px;height:18px;border-radius:4px;background:#8f9ff7;"></span>#8f9ff7 Target</div>` +
        `    </div>` +
        `  </div>` +
        `</div></div>`;

      const urlInput = document.getElementById('banner-url-input');
      document.getElementById('btn-apply-banner').addEventListener('click', () => {
        const val = urlInput.value.trim();
        if (!val) return;
        state.customBannerUrl = val;
        showToast('Custom banner loaded across prototype!');
        renderRightPane();
      });
      const resetBtn = document.getElementById('btn-reset-banner');
      if (resetBtn) resetBtn.addEventListener('click', () => {
        state.customBannerUrl = null;
        showToast('Restored the website’s banner.');
        renderRightPane();
      });
      const dz = document.getElementById('banner-drop-zone');
      dz.addEventListener('dragover', (e) => { e.preventDefault(); dz.classList.add('drag-over'); });
      dz.addEventListener('dragleave', () => dz.classList.remove('drag-over'));
      dz.addEventListener('drop', (e) => {
        e.preventDefault();
        dz.classList.remove('drag-over');
        const file = e.dataTransfer.files && e.dataTransfer.files[0];
        if (file && file.type.startsWith('image/')) {
          state.customBannerUrl = URL.createObjectURL(file);
          showToast(`Loaded "${file.name}" as live banner!`);
          renderRightPane();
        }
      });
      document.getElementById('preview-scroll').addEventListener('scroll', syncBlueprintGeometry, { passive: true });
      syncBlueprintGeometry();
      return;
    }

    if (item.type === 'app') {
      const isTwinPanes = item.name === TWIN_PANES_APP;
      rightHeader.innerHTML =
        `<div class="breadcrumbs"><span class="crumb current">Application</span><span class="crumb-sep">·</span><span>${escapeHtml(item.name)}</span></div>` +
        `<span class="focus-pill"><span class="focus-dot"></span>${rightRole}</span>`;

      rightBody.innerHTML =
        `<div class="right-scroll"><div class="preview-container">` +
        `  <div class="card" style="display:flex;flex-direction:column;gap:14px;">` +
        `    <div class="card-eyebrow"><span>${isTwinPanes ? 'APPLE SILICON · MACOS 15 OR LATER' : escapeHtml(item.kind)}</span><span>${formatSize(item.size, item.type)}</span></div>` +
        `    <h2 style="font-size:20px;color:var(--text-primary);">${escapeHtml(item.name)}</h2>` +
        `    <p style="color:var(--text-muted);">${escapeHtml(item.content)}</p>` +
        `    <div style="display:flex;flex-wrap:wrap;gap:8px;">` +
        `      <button class="btn-primary" id="btn-rel-dual">Open /Applications beside it</button>` +
        `      <button class="btn-secondary" id="btn-rel-hex">Inspect Bytes (Hex)</button>` +
        (isTwinPanes ? `      <button class="btn-secondary" id="btn-rel-dl" data-download-guard="true">Build it from source</button>` : '') +
        `    </div>` +
        `  </div>` +
        `</div></div>`;

      document.getElementById('btn-rel-dual').addEventListener('click', () => {
        state.rightPath = ['/Applications'];
        setRightMode('dual');
        showToast(`Press F5 to copy ${item.name} to /Applications.`);
      });
      document.getElementById('btn-rel-hex').addEventListener('click', () => setRightMode('hex'));
      if (isTwinPanes) document.getElementById('btn-rel-dl').addEventListener('click', () => openInstallModal(false));
      syncBlueprintGeometry();
      return;
    }

    // VirtualTextView for .swift / .json / .sha256 / CHANGELOG.md
    const lines = (item.content || '').split('\n');
    const gutterNums = lines.map((_, idx) => idx + 1).join('\n');
    rightHeader.innerHTML =
      `<div class="breadcrumbs"><span class="crumb current">VirtualTextView</span><span class="crumb-sep">·</span><span>${escapeHtml(item.name)}</span></div>` +
      `<div style="display:flex;align-items:center;gap:6px;">` +
      `  <button class="btn-secondary" id="btn-code-hex" style="padding:2px 8px;font-size:11px;">Hex (H)</button>` +
      `  <button class="btn-secondary" id="btn-code-edit" style="padding:2px 8px;font-size:11px;">Edit (F4)</button>` +
      `</div>`;

    rightBody.innerHTML =
      `<div class="right-scroll"><div class="preview-container">` +
      `  <div class="code-viewer">` +
      `    <div class="code-viewer-bar"><span>${escapeHtml(item.uti)} · ${lines.length} lines · ${formatSize(item.size, 'file')}</span><span style="color:var(--indigo-soft);">UTF-8 · LF</span></div>` +
      `    <div class="code-lines"><div class="code-gutter">${gutterNums}</div><div class="code-body">${highlightCode(item.content || '')}</div></div>` +
      `  </div>` +
      `</div></div>`;

    document.getElementById('btn-code-hex').addEventListener('click', () => setRightMode('hex'));
    document.getElementById('btn-code-edit').addEventListener('click', () => setRightMode('edit'));
    syncBlueprintGeometry();
  }

  /* =======================================================================
     9. NORTON COMMANDER OPERATIONS (F2, F5, F6, F7, F8)
     ======================================================================= */
  /** The side whose file list has the cursor: the right one only while it lists files. */
  function fileSide() {
    return state.activePane === 'right' && state.rightMode === 'dual' ? 'right' : 'left';
  }

  function opCopyOrMove(isMove) {
    const srcSide = fileSide();
    focusPane(srcSide, false);
    if (state.rightMode !== 'dual') setRightMode('dual');
    const dstSide = srcSide === 'left' ? 'right' : 'left';
    const srcPath = srcSide === 'left' ? state.leftPath : state.rightPath;
    const dstPath = dstSide === 'left' ? state.leftPath : state.rightPath;
    const srcList = getDirItems(srcPath);
    const dstList = getDirItems(dstPath);
    const selName = srcSide === 'left' ? state.leftSelected : state.rightSelected;

    if (!selName || selName === '..') {
      showToast(`Select a file or folder to ${isMove ? 'move' : 'copy'}.`);
      return;
    }
    const idx = srcList.findIndex((x) => x.name === selName);
    if (idx === -1) return;

    // A moved folder stays the same object, so an Undo from before the move still finds it.
    const moved = isMove ? srcList[idx] : structuredClone(srcList[idx]);
    const existingIdx = dstList.findIndex((x) => x.name === moved.name);
    if (existingIdx !== -1) dstList.splice(existingIdx, 1);
    dstList.push(moved);

    if (isMove) {
      srcList.splice(idx, 1);
      const nextSel = srcList[Math.min(idx, srcList.length - 1)];
      if (srcSide === 'left') state.leftSelected = nextSel ? nextSel.name : (srcPath.length > 1 ? '..' : null);
      else state.rightSelected = nextSel ? nextSel.name : (srcPath.length > 1 ? '..' : null);
    }

    if (dstSide === 'left') state.leftSelected = moved.name;
    else state.rightSelected = moved.name;

    audio.playTransferSweep(srcSide === 'left' ? 'left-to-right' : 'right-to-left');
    renderAll();

    if (moved.name === TWIN_PANES_APP && dstPath.join('/') === '/Applications') {
      openInstallModal(true);
    } else {
      showToast(`${isMove ? 'Moved' : 'Copied'} "${moved.name}" → ${dstPath.join('/')}`);
    }
  }

  function opOpenPrompt(mode) {
    state.promptMode = mode;
    const side = fileSide();
    const pathArr = side === 'left' ? state.leftPath : state.rightPath;
    if (mode === 'mkdir') {
      promptTitle.textContent = 'New Folder (F7)';
      promptHint.textContent = `Create inside: ${pathArr.join('/')}/`;
      promptInput.value = '';
      promptInput.placeholder = 'folder-name';
      promptSubmit.textContent = 'Create Folder';
    } else {
      const sel = getSelectedItem(side);
      if (!sel || sel.name === '..') return;
      promptTitle.textContent = 'Rename (F2)';
      promptHint.textContent = `Rename "${sel.name}"`;
      promptInput.value = sel.name;
      promptInput.placeholder = sel.name;
      promptSubmit.textContent = 'Rename';
    }
    openModal(promptModal, promptInput);
    promptInput.select();
  }

  function opTrash() {
    const side = fileSide();
    const pathArr = side === 'left' ? state.leftPath : state.rightPath;
    const list = getDirItems(pathArr);
    const selName = side === 'left' ? state.leftSelected : state.rightSelected;
    if (!selName || selName === '..') return;
    const idx = list.findIndex((x) => x.name === selName);
    if (idx === -1) return;

    const removed = list.splice(idx, 1)[0];
    const nextSel = list[Math.min(idx, list.length - 1)];
    if (side === 'left') state.leftSelected = nextSel ? nextSel.name : (pathArr.length > 1 ? '..' : null);
    else state.rightSelected = nextSel ? nextSel.name : (pathArr.length > 1 ? '..' : null);

    renderAll();
    showToast(`Moved "${removed.name}" to Trash`, () => {
      if (list.some((x) => x.name === removed.name)) {
        showToast(`"${removed.name}" already exists.`);
        return;
      }
      list.splice(Math.min(idx, list.length), 0, removed);
      if (getDirItems(state.leftPath) === list) state.leftSelected = removed.name;
      if (getDirItems(state.rightPath) === list) state.rightSelected = removed.name;
      renderAll();
    });
  }

  /* =======================================================================
     10. AUDIENCE DIAL, FOCUS & MODE CONTROLS
     ======================================================================= */
  function setSplitPct(pct) {
    state.splitPct = clamp(pct, 20, 80);
    const dial = (state.splitPct - 20) / 60;
    rootEl.style.setProperty('--dial', dial.toFixed(4));
    rootEl.style.setProperty('--craft-w', (1 - dial).toFixed(4));
    rootEl.style.setProperty('--sys-w', dial.toFixed(4));
    rootEl.style.setProperty('--left-pct', state.splitPct + '%');

    bodyEl.classList.remove('dial-craft', 'dial-balanced', 'dial-systems');
    let modeWord = 'BALANCED';
    if (state.splitPct < 36) { bodyEl.classList.add('dial-craft'); modeWord = 'CRAFT'; }
    else if (state.splitPct > 64) { bodyEl.classList.add('dial-systems'); modeWord = 'SYSTEMS'; }
    else { bodyEl.classList.add('dial-balanced'); }

    dividerLabel.textContent = `${Math.round(state.splitPct)}% ${modeWord}`;
    topDialVal.textContent = dial.toFixed(2);
    divider.setAttribute('aria-valuenow', String(Math.round(state.splitPct)));
    mobileSlider.value = Math.round(state.splitPct);

    dialPresetBtns.forEach((btn) => {
      btn.classList.toggle('active', Math.abs(state.splitPct - Number(btn.dataset.snap)) < 6);
    });

    updateDialReadouts();
    syncBlueprintGeometry();
  }

  function updateDialReadouts() {
    const dial = (state.splitPct - 20) / 60;
    const sPct = Math.round(dial * 100);
    document.querySelectorAll('.js-craft-pct').forEach((el) => { el.textContent = (100 - sPct) + '%'; });
    document.querySelectorAll('.js-sys-pct').forEach((el) => { el.textContent = sPct + '%'; });
  }

  function cycleDial() {
    if (state.splitPct < 36) setSplitPct(50);
    else if (state.splitPct < 64) setSplitPct(78);
    else setSplitPct(22);
  }

  /** Makes a pane active and gives it the keyboard. */
  function focusPane(side, playSweep) {
    setActivePane(side, playSweep);
    (side === 'left' ? leftPane : rightPane).focus({ preventScroll: true });
  }

  function setActivePane(side, playSweep = true) {
    if (state.activePane === side) return;
    const prev = state.activePane;
    state.activePane = side;
    leftPane.classList.toggle('pane-focused', side === 'left');
    rightPane.classList.toggle('pane-focused', side === 'right');
    leftFocusPill.innerHTML = `<span class="focus-dot"></span>${side === 'left' ? 'ACTIVE' : 'TARGET'}`;
    const rp = rightHeader.querySelector('.focus-pill');
    if (rp) rp.innerHTML = `<span class="focus-dot"></span>${side === 'right' ? 'ACTIVE' : 'TARGET'}`;
    if (playSweep) {
      audio.playTransferSweep(prev === 'left' ? 'left-to-right' : 'right-to-left');
    }
  }

  function setRightMode(mode) {
    state.rightMode = mode;
    modeBtns.forEach((b) => b.classList.toggle('active', b.dataset.mode === mode));
    document.getElementById('fk-f3').classList.toggle('active', mode === 'preview');
    document.getElementById('fk-f4').classList.toggle('active', mode === 'edit');
    renderRightPane();
    if (isNarrow()) showNarrowPane(mode === 'dual' ? 'apps' : 'right');
  }

  const NARROW_WIDTH = 780; // matches the stylesheet's breakpoint
  const isNarrow = () => window.innerWidth < NARROW_WIDTH;

  function showMobileTab(tab) {
    if (tab === 'apps') setRightMode('dual');
    else if (tab === 'right' && state.rightMode === 'dual') setRightMode('preview');
    showNarrowPane(tab);
  }

  /** On a phone, shows one pane at a time and marks its tab. */
  function showNarrowPane(tab) {
    bodyEl.classList.toggle('mob-show-files', tab === 'files');
    bodyEl.classList.toggle('mob-show-right', tab !== 'files');
    mobTabFiles.classList.toggle('active', tab === 'files');
    mobTabRight.classList.toggle('active', tab === 'right');
    mobTabApps.classList.toggle('active', tab === 'apps');
    syncBlueprintGeometry();
  }

  function renderAll() {
    renderFileList('left', leftBreadcrumbs, leftTbody, leftFooterLeft);
    renderRightPane();
  }

  function showToast(msg, undoFn) {
    const el = document.createElement('div');
    el.className = 'toast';
    el.innerHTML = `<span>${escapeHtml(msg)}</span>`;
    if (undoFn) {
      const btn = document.createElement('button');
      btn.className = 'btn-secondary';
      btn.style.cssText = 'padding:2px 8px;font-size:11px;';
      btn.textContent = 'Undo';
      btn.addEventListener('click', () => { undoFn(); el.remove(); });
      el.appendChild(btn);
    }
    toastContainer.appendChild(el);
    setTimeout(() => el.remove(), 4200);
  }

  let focusBeforeModal = null;

  const openedModal = () => document.querySelector('.modal-backdrop.open');

  function openModal(modal, firstFocus) {
    focusBeforeModal = document.activeElement;
    modal.classList.add('open');
    firstFocus.focus();
  }

  function closeModal() {
    const modal = openedModal();
    if (!modal) return;
    modal.classList.remove('open');
    if (focusBeforeModal && focusBeforeModal.isConnected && focusBeforeModal !== bodyEl) focusBeforeModal.focus();
    else focusPane(state.activePane, false);
  }

  function openInstallModal(celebrate) {
    installCelebration.style.display = celebrate ? 'block' : 'none';
    openModal(installModal, document.getElementById('btn-copy-commands'));
  }

  /** Keeps Tab inside the open dialog. */
  function wrapModalFocus(e, modal) {
    const stops = Array.from(modal.querySelectorAll('a[href], button, input'));
    const first = stops[0], last = stops[stops.length - 1];
    if (e.shiftKey && document.activeElement === first) { e.preventDefault(); last.focus(); }
    else if (!e.shiftKey && document.activeElement === last) { e.preventDefault(); first.focus(); }
  }

  /* =======================================================================
     11. EVENT WIRING
     ======================================================================= */
  modeBtns.forEach((btn) => btn.addEventListener('click', () => setRightMode(btn.dataset.mode)));
  dialPresetBtns.forEach((btn) => btn.addEventListener('click', () => setSplitPct(Number(btn.dataset.snap))));
  document.getElementById('btn-cycle-dial').addEventListener('click', cycleDial);
  mobileSlider.addEventListener('input', (e) => setSplitPct(Number(e.target.value)));
  mobTabFiles.addEventListener('click', () => showMobileTab('files'));
  mobTabRight.addEventListener('click', () => showMobileTab('right'));
  mobTabApps.addEventListener('click', () => showMobileTab('apps'));

  leftPane.addEventListener('mousedown', () => setActivePane('left', true));
  rightPane.addEventListener('mousedown', () => setActivePane('right', true));

  // Draggable Divider with BinauralAudioEngine detent tracking
  let dragging = false;
  divider.addEventListener('pointerdown', (e) => {
    dragging = true;
    divider.classList.add('dragging');
    divider.setPointerCapture(e.pointerId);
    e.preventDefault();
  });
  divider.addEventListener('pointermove', (e) => {
    if (!dragging) return;
    const rect = workspace.getBoundingClientRect();
    const ratio = clamp((e.clientX - rect.left) / rect.width, 0.2, 0.8);
    setSplitPct(ratio * 100);
    audio.updateDividerPosition(ratio);
  });
  const endDrag = (e) => {
    if (!dragging) return;
    dragging = false;
    divider.classList.remove('dragging');
    audio.resetDividerTracking();
    try { divider.releasePointerCapture(e.pointerId); } catch (_) {}
  };
  divider.addEventListener('pointerup', endDrag);
  divider.addEventListener('pointercancel', endDrag);
  divider.addEventListener('dblclick', () => setSplitPct(50));

  // Bottom Bar Controls
  document.getElementById('fk-f2').addEventListener('click', () => opOpenPrompt('rename'));
  document.getElementById('fk-f3').addEventListener('click', () => setRightMode('preview'));
  document.getElementById('fk-f4').addEventListener('click', () => setRightMode('edit'));
  document.getElementById('fk-f5').addEventListener('click', () => opCopyOrMove(false));
  document.getElementById('fk-f6').addEventListener('click', () => opCopyOrMove(true));
  document.getElementById('fk-f7').addEventListener('click', () => opOpenPrompt('mkdir'));
  document.getElementById('fk-f8').addEventListener('click', opTrash);

  audioToggleBtn.addEventListener('click', () => {
    const on = xray.toggleAudio();
    showToast(on ? 'Binaural stereo audio enabled' : 'Binaural audio muted');
  });
  xrayToggleBtn.addEventListener('click', () => xray.toggleLock());

  // Download Modal
  document.getElementById('btn-open-download').addEventListener('click', () => openInstallModal(false));
  document.getElementById('btn-close-install').addEventListener('click', closeModal);
  document.getElementById('btn-copy-commands').addEventListener('click', async () => {
    try {
      await navigator.clipboard.writeText(document.getElementById('install-commands').textContent);
      showToast('Copied the commands');
    } catch (_) {
      showToast('Your browser blocked copying. Select the commands instead.');
    }
  });

  // Prompt Modal (Mkdir / Rename)
  document.getElementById('btn-close-prompt').addEventListener('click', closeModal);
  document.getElementById('btn-cancel-prompt').addEventListener('click', closeModal);
  promptForm.addEventListener('submit', (e) => {
    e.preventDefault();
    const val = promptInput.value.trim().replace(/\//g, '');
    if (!val) return;
    const side = fileSide();
    const pathArr = side === 'left' ? state.leftPath : state.rightPath;
    const list = getDirItems(pathArr);

    if (state.promptMode === 'mkdir') {
      if (list.some((x) => x.name === val)) { showToast(`"${val}" already exists.`); return; }
      list.push({ name: val, type: 'dir', kind: 'Folder', perms: 'drwxr-xr-x', uti: 'public.folder', size: 0, modified: 'Just now', children: [] });
      if (side === 'left') state.leftSelected = val; else state.rightSelected = val;
      showToast(`Created folder "${val}/"`);
    } else if (state.promptMode === 'rename') {
      const sel = getSelectedItem(side);
      if (list.some((x) => x !== sel && x.name === val)) { showToast(`"${val}" already exists.`); return; }
      if (sel) {
        sel.name = val;
        if (side === 'left') state.leftSelected = val; else state.rightSelected = val;
        showToast(`Renamed to "${val}"`);
      }
    }
    closeModal();
    renderAll();
  });

  // Keyboard Shortcuts & Navigation
  const DIVIDER_KEY_STEP = 5; // percent of the window
  /** Set by Escape: Tab then moves through the page's controls instead of switching panes. */
  let tabLeavesPanes = false;

  // After a click on a button, the keyboard goes on working the panes.
  document.addEventListener('click', (e) => {
    const clicked = e.detail > 0 && e.target instanceof Element && e.target.closest('button');
    const focused = document.activeElement;
    if (!clicked || openedModal() || (focused && focused.matches('input, textarea'))) return;
    tabLeavesPanes = false;
    focusPane(state.activePane, false);
  });
  [['left', leftPane], ['right', rightPane]].forEach(([side, pane]) => {
    pane.addEventListener('pointerdown', () => { tabLeavesPanes = false; });
    pane.addEventListener('focus', () => setActivePane(side, false));
  });

  window.addEventListener('keydown', (e) => {
    const modal = openedModal();
    if (modal) {
      if (e.key === 'Escape') closeModal();
      else if (e.key === 'Tab') wrapModalFocus(e, modal);
      return;
    }
    if (e.key === 'Escape') {
      // From the editor, back to the files; from there, Tab goes on to the page's buttons.
      if (e.target instanceof Element && e.target.matches('input, textarea')) focusPane('left', false);
      else tabLeavesPanes = true;
      return;
    }
    if ((e.metaKey || e.ctrlKey) && e.key === '\\') { e.preventDefault(); cycleDial(); return; }
    if ((e.metaKey || e.ctrlKey) && e.key === '2') {
      e.preventDefault();
      setRightMode(state.rightMode === 'dual' ? 'preview' : 'dual');
      return;
    }

    const focused = document.activeElement;
    const typing = focused !== null && focused.matches('input, textarea');
    if (e.key === 'F3') { e.preventDefault(); if (typing) focusPane('left', false); setRightMode('preview'); return; }
    if (typing || e.metaKey || e.ctrlKey || e.altKey) return;
    // A focused button or link keeps its own Return and Tab.
    const onControl = focused !== null && focused.closest('a, button, #divider') !== null;
    if (onControl && (e.key === 'Enter' || e.key === 'Tab')) return;
    if (focused === divider && (e.key === 'ArrowLeft' || e.key === 'ArrowRight')) {
      e.preventDefault();
      setSplitPct(state.splitPct + (e.key === 'ArrowLeft' ? -DIVIDER_KEY_STEP : DIVIDER_KEY_STEP));
      return;
    }

    if (e.key === 'F2') { e.preventDefault(); opOpenPrompt('rename'); return; }
    if (e.key === 'F4') { e.preventDefault(); setRightMode('edit'); return; }
    if (e.key === 'F5') { e.preventDefault(); opCopyOrMove(false); return; }
    if (e.key === 'F6') { e.preventDefault(); opCopyOrMove(true); return; }
    if (e.key === 'F7') { e.preventDefault(); opOpenPrompt('mkdir'); return; }
    if (e.key === 'F8') { e.preventDefault(); opTrash(); return; }
    if (e.key === 'h' || e.key === 'H') { e.preventDefault(); setRightMode(state.rightMode === 'hex' ? 'preview' : 'hex'); return; }
    if (e.key === 'Tab') {
      if (tabLeavesPanes) return;
      e.preventDefault();
      focusPane(state.activePane === 'left' ? 'right' : 'left', true);
      return;
    }
    if (e.key === 'ArrowDown' || e.key === 'ArrowUp' || e.key === 'Enter') tabLeavesPanes = false;

    const side = fileSide();
    const tbody = side === 'left' ? leftTbody : document.getElementById('right-tbody');
    if (!tbody) return;
    const rows = Array.from(tbody.querySelectorAll('tr.file-row'));
    if (!rows.length) return;
    const curName = side === 'left' ? state.leftSelected : state.rightSelected;
    let idx = rows.findIndex((r) => r.dataset.name === curName);
    if (idx === -1) idx = 0;

    if (e.key === 'ArrowDown' || e.key === 'j') {
      e.preventDefault();
      const next = rows[Math.min(rows.length - 1, idx + 1)];
      if (side === 'left') state.leftSelected = next.dataset.name; else state.rightSelected = next.dataset.name;
      state.hexCursor = 0;
      audio.playPaneTick(side);
      renderAll();
    } else if (e.key === 'ArrowUp' || e.key === 'k') {
      e.preventDefault();
      const prev = rows[Math.max(0, idx - 1)];
      if (side === 'left') state.leftSelected = prev.dataset.name; else state.rightSelected = prev.dataset.name;
      state.hexCursor = 0;
      audio.playPaneTick(side);
      renderAll();
    } else if (e.key === 'Enter') {
      e.preventDefault();
      activateSelectedRow(side);
    } else if (e.key === 'Backspace') {
      e.preventDefault();
      const pathArr = side === 'left' ? state.leftPath : state.rightPath;
      if (pathArr.length > 1) {
        pathArr.pop();
        const list = getDirItems(pathArr);
        if (side === 'left') state.leftSelected = list[0] ? list[0].name : null;
        else state.rightSelected = list[0] ? list[0].name : null;
        audio.playPaneTick(side);
        renderAll();
      }
    }
  });

  window.addEventListener('resize', syncBlueprintGeometry, { passive: true });

  /* =======================================================================
     12. IMMEDIATE INITIALIZATION
     ======================================================================= */
  setSplitPct(50);
  renderAll();
  if (isNarrow()) showNarrowPane('right');
  focusPane('left', false);
})();
