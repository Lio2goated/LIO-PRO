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
  const key = e.key.length === 1 ? e.key.toUpperCase() : e.key;
  if (key === "?") return "?";
  return [e.ctrlKey || e.metaKey ? "Ctrl" : null, e.altKey ? "Alt" : null, e.shiftKey ? "Shift" : null, key].filter(Boolean).join("+");
};

/**
 * Which editor action a key press means, or null. Typing in a text box keeps its normal keys:
 * only Ctrl shortcuts and Escape work there (Delete, arrows and ? stay with the text box).
 */
export function actionFor(e, { typing = false } = {}) {
  const k = norm(e);
  const hit = SHORTCUTS.find((s) => s.keys === k);
  if (!hit) return null;
  if (typing && !(k.startsWith("Ctrl+") || k === "Escape")) return null;
  if (typing && (hit.action === "deleteStep" || hit.action === "moveLeft" || hit.action === "moveRight")) return null;
  return hit.action;
}
