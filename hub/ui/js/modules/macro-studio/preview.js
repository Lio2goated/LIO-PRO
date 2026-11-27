// Preview: plays a macro on its timeline INSIDE Lio Hub only - nothing is sent to other apps.
// Waits are real (capped at 3 s each, like the website's preview) so you can feel the timing.
import { timeline, describeStep, validate } from "./model.js";

/** First reason a macro cannot be previewed, or null when it is safe to preview in the editor. */
export function previewError(m, all = []) {
  return validate(m, all)[0] || null;
}

export const PREVIEW_CAP = 3000;

/** The schedule a preview follows: when each step starts (ms from the beginning). */
export function previewPlan(m) {
  let t = 0;
  return timeline(m).map((it) => { const d = it.step.type === "wait" ? Math.min(it.duration, PREVIEW_CAP) : it.duration; const p = { index: it.index, at: t, duration: d, text: describeStep(it.step) }; t += d; return p; });
}

/** Runs a preview. onStep(i, text) per step, onDone(stopped), onError(error) for callback failures. Returns { stop() }. */
export function startPreview(m, { onStep, onDone, onError, all = [], setTimer = setTimeout, clearTimer = clearTimeout } = {}) {
  const error = previewError(m, all);
  if (error) throw new Error(error);
  const plan = previewPlan(m);
  const timers = []; let finished = false;
  const clearScheduled = () => timers.splice(0).forEach((id) => {
    try { clearTimer(id); } catch { /* Best-effort cleanup for host timers. */ }
  });
  const reportError = (error) => {
    try { onError?.(error); } catch { /* Error reporting must not create another uncaught timer error. */ }
  };
  const finish = (stopped) => {
    if (finished) return;
    finished = true;
    clearScheduled();
    try { onDone?.(stopped); } catch (error) { reportError(error); }
  };
  try {
    plan.forEach((p) => timers.push(setTimer(() => {
      if (finished) return;
      try { onStep?.(p.index, p.text); }
      catch (error) { finish(true); reportError(error); }
    }, p.at)));
    const end = plan.length ? plan[plan.length - 1].at + plan[plan.length - 1].duration : 0;
    timers.push(setTimer(() => finish(false), end));
    return { stop: () => finish(true), plan, length: end };
  } catch (error) {
    finished = true;
    clearScheduled();
    throw error;
  }
}
