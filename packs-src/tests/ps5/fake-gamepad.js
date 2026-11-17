// Simulated controller for tests. window.__pad.set({axes:[..], buttons:{6:0.5}}) ; __pad.connect()/disconnect()
(function () {
  const state = { connected: false, axes: [0, 0, 0, 0], buttons: Array.from({ length: 17 }, () => ({ pressed: false, touched: false, value: 0 })), rumbles: 0, noise: 0, haptics: true };
  const pad = () => ({
    id: "DualSense Wireless Controller (STANDARD GAMEPAD Vendor: 054c Product: 0ce6)", index: 0, connected: true, mapping: "standard", timestamp: performance.now(),
    axes: state.axes.map(v => v + (state.noise ? (Math.random() * 2 - 1) * state.noise : 0)),
    buttons: state.buttons.map(b => ({ ...b })),
    vibrationActuator: state.haptics ? { type: "dual-rumble", playEffect: async () => { state.rumbles++; return "complete"; } } : undefined
  });
  navigator.getGamepads = () => state.connected ? [pad(), null, null, null] : [null, null, null, null];
  window.__pad = {
    state,
    connect() { state.connected = true; const e = new Event("gamepadconnected"); e.gamepad = pad(); window.dispatchEvent(e); },
    disconnect() { state.connected = false; },
    set({ axes, buttons, noise, haptics }) {
      if (axes) state.axes = axes;
      if (buttons) Object.entries(buttons).forEach(([i, v]) => state.buttons[i] = { pressed: v > 0.5, touched: v > 0, value: v });
      if (noise !== undefined) state.noise = noise;
      if (haptics !== undefined) state.haptics = haptics;
    }
  };
})();
