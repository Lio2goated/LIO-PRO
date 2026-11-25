// Lio Hub's own line icons (24x24, drawn for the hub; currentColor so they follow the theme).
const svg = (body) => `<svg viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round">${body}</svg>`;

export const ICONS = {
  logo: `<svg viewBox="0 0 1024 1024" width="30" height="30"><rect x="64" y="64" width="896" height="896" rx="200" fill="#0b0b0b" stroke="#8b3dff" stroke-width="44"/><path d="M560 180 L300 560 H480 L430 844 L724 420 H540 Z" fill="#8b3dff" stroke="#fff" stroke-width="22" stroke-linejoin="round"/></svg>`,
  home: svg(`<path d="M3 11.5 12 4l9 7.5"/><path d="M5.5 10v9.5h13V10"/><path d="M10 19.5v-5h4v5"/>`),
  tweaks: svg(`<path d="M13 2 4 14h7l-1 8 9-12h-7z"/>`),
  macro: svg(`<rect x="3" y="5" width="18" height="14" rx="2.5"/><path d="M7 9h2M11 9h2M15 9h2M7 13h10"/><circle cx="18.5" cy="16.5" r="0.6" fill="currentColor"/>`),
  controller: svg(`<path d="M7.5 8h9a4.5 4.5 0 0 1 4.4 5.5l-.8 3.6a2 2 0 0 1-3.4.9L14.6 16H9.4l-2.1 2a2 2 0 0 1-3.4-.9l-.8-3.6A4.5 4.5 0 0 1 7.5 8Z"/><path d="M8 11v3M6.5 12.5h3"/><circle cx="15.5" cy="11.5" r=".7" fill="currentColor"/><circle cx="17.3" cy="13.3" r=".7" fill="currentColor"/>`),
  keyboard: svg(`<rect x="2.5" y="6" width="19" height="12" rx="2"/><path d="M6 9.5h.01M9 9.5h.01M12 9.5h.01M15 9.5h.01M18 9.5h.01M6 12.5h.01M18 12.5h.01M8 15h8"/><path d="M9 12.5h6"/>`),
  mouse: svg(`<rect x="6" y="3" width="12" height="18" rx="6"/><path d="M12 3v6M6 9.5h12"/>`),
  settings: svg(`<circle cx="12" cy="12" r="3"/><path d="M19.4 15a1.7 1.7 0 0 0 .3 1.8l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.7 1.7 0 0 0-1.8-.3 1.7 1.7 0 0 0-1 1.5V21a2 2 0 1 1-4 0v-.1a1.7 1.7 0 0 0-1.1-1.5 1.7 1.7 0 0 0-1.8.3l-.1.1a2 2 0 1 1-2.8-2.8l.1-.1a1.7 1.7 0 0 0 .3-1.8 1.7 1.7 0 0 0-1.5-1H3a2 2 0 1 1 0-4h.1a1.7 1.7 0 0 0 1.5-1.1 1.7 1.7 0 0 0-.3-1.8l-.1-.1a2 2 0 1 1 2.8-2.8l.1.1a1.7 1.7 0 0 0 1.8.3H9a1.7 1.7 0 0 0 1-1.5V3a2 2 0 1 1 4 0v.1a1.7 1.7 0 0 0 1 1.5 1.7 1.7 0 0 0 1.8-.3l.1-.1a2 2 0 1 1 2.8 2.8l-.1.1a1.7 1.7 0 0 0-.3 1.8V9a1.7 1.7 0 0 0 1.5 1H21a2 2 0 1 1 0 4h-.1a1.7 1.7 0 0 0-1.5 1Z"/>`),
  external: svg(`<path d="M14 4h6v6"/><path d="M20 4 11 13"/><path d="M19 14v5a1 1 0 0 1-1 1H5a1 1 0 0 1-1-1V6a1 1 0 0 1 1-1h5"/>`),
  shield: svg(`<path d="M12 3 5 6v5c0 4.4 3 8.3 7 10 4-1.7 7-5.6 7-10V6z"/><path d="m9 12 2 2 4-4"/>`),
};
