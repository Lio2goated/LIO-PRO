// Undo / redo for the macro library: every edit stores a snapshot; up to 100 steps back.
export function createHistory(initial, limit = 100) {
  const snap = (v) => JSON.parse(JSON.stringify(v));
  let past = [], present = snap(initial), future = [];
  return {
    get: () => snap(present),
    /** Records a change. Identical states are ignored, so a no-op isn't an undo step. */
    commit(next) {
      const n = snap(next);
      if (JSON.stringify(n) === JSON.stringify(present)) return false;
      past.push(present); if (past.length > limit) past.shift();
      present = n; future = [];
      return true;
    },
    undo() { if (!past.length) return null; future.push(present); present = past.pop(); return snap(present); },
    redo() { if (!future.length) return null; past.push(present); present = future.pop(); return snap(present); },
    canUndo: () => past.length > 0,
    canRedo: () => future.length > 0,
    reset(v) { past = []; future = []; present = snap(v); },
  };
}
