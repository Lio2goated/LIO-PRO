// Keyboard shortcuts for the Macro Studio editor.
export const SHORTCUTS = [
  { keys: "Ctrl+Z", action: "undo", label: "Undo" },
  { keys: "Ctrl+Y", action: "redo", label: "Redo" },
  { keys: "Ctrl+Shift+Z", action: "redo", label: "Redo" },
  { keys: "Ctrl+N", action: "new", label: "New macro" },
  { keys: "Ctrl+D", action: "duplicate", label: "Duplicate macro" },
  { keys: "Ctrl+S", action: "save", label: "Save now" },
  { keys: "Ctrl+Enter", action: "preview", label: "Preview / stop preview" },
  { keys: "Escape", action: "stop", label: "Stop preview" },
  { keys: "Delete", action: "deleteStep", label: "Delete selected step", needsSelection: true },
  { keys: "Ctrl+ArrowLeft", action: "moveLeft", label: "Move step earlier", needsSelection: true },
  { keys: "Ctrl+ArrowRight", action: "moveRight", label: "Move step later", needsSelection: true },
  { keys: "?", action: "help", label: "Show these shortcuts" },
];

const norm = (e) => {
  if (!e || typeof e.key !== "string" || !e.key) return null;
  const key = e.key.length === 1 ? e.key.toUpperCase() : e.key;
  if (key === "?") return "?";
  return [e.ctrlKey || e.metaKey ? "Ctrl" : null, e.altKey ? "Alt" : null, e.shiftKey ? "Shift" : null, key].filter(Boolean).join("+");
};

/**
 * Which editor action a key press means, or null. Typing in a text box keeps its normal keys:
 * only Ctrl shortcuts and Escape work there (Delete, arrows and ? stay with the text box).
 */
export function actionFor(e, { typing = false } = {}) {
  // Ignore missing or malformed events rather than throwing from a global key handler.
  if (!e || typeof e !== "object") return null;
  // IME composition owns its keys (including Ctrl+Enter and Escape) until composition ends.
  if (e.isComposing === true || e.keyCode === 229) return null;
  const k = norm(e);
  if (!k) return null;
  const hit = SHORTCUTS.find((s) => s.keys === k);
  if (!hit) return null;
  if (typing && !(k.startsWith("Ctrl+") || k === "Escape")) return null;
  if (typing && (hit.action === "deleteStep" || hit.action === "moveLeft" || hit.action === "moveRight")) return null;
  return hit.action;
}

/** Prevent held keys from repeating actions that create, duplicate, delete or toggle previews. */
export function shouldRunEditorAction(action, e) {
  if (!action || !e) return false;
  return !(e.repeat === true && ["preview", "new", "duplicate", "deleteStep"].includes(action));
}

/** Macro trigger shortcuts fire once per physical key press, never while IME composition is active. */
export function shouldTriggerMacro(e) {
  return !!e && e.repeat !== true && e.isComposing !== true && e.keyCode !== 229;
}

/** Return the timeline step selected by a navigation key, or null when it does not apply. */
export function timelineTargetFor(e, index, count) {
  if (!e || e.ctrlKey || e.metaKey || e.altKey || !Number.isInteger(count) || count < 1 || !Number.isInteger(index) || index < 0 || index >= count) return null;
  if (e.key === "ArrowRight") return Math.min(count - 1, index + 1);
  if (e.key === "ArrowLeft") return Math.max(0, index - 1);
  if (e.key === "Home") return 0;
  if (e.key === "End") return count - 1;
  return null;
}

/** Keep one timeline option in the Tab order, falling back to the first after selection is invalidated. */
export function timelineTabIndexFor(index, selectedIndex, count) {
  if (!Number.isInteger(index) || !Number.isInteger(count) || count < 1 || index < 0 || index >= count) return -1;
  if (Number.isInteger(selectedIndex) && selectedIndex >= 0 && selectedIndex < count) return index === selectedIndex ? 0 : -1;
  return index === 0 ? 0 : -1;
}

/** Return the adjacent reorder target, or null when the selection/direction is invalid or at an edge. */
export function timelineReorderTargetFor(index, delta, count) {
  if (!Number.isInteger(count) || count < 1 || !Number.isInteger(index) || index < 0 || index >= count || !Number.isInteger(delta) || Math.abs(delta) !== 1) return null;
  const target = index + delta;
  return target >= 0 && target < count ? target : null;
}

/** Choose a safe timeline focus target after a render or removal. */
export function timelineFocusIndexFor(preferredIndex, selectedIndex, count) {
  if (!Number.isInteger(count) || count < 1) return null;
  if (Number.isInteger(preferredIndex) && preferredIndex >= 0 && preferredIndex < count) return preferredIndex;
  if (Number.isInteger(selectedIndex) && selectedIndex >= 0 && selectedIndex < count) return selectedIndex;
  return 0;
}
