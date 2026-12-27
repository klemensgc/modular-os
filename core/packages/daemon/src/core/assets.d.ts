declare module '*.png' { const bytes: Uint8Array; export default bytes; }
declare module '*.ttf' { const bytes: Uint8Array; export default bytes; }
declare module '*.wasm' { const bytes: Uint8Array; export default bytes; }
declare module '*.txt' { const text: string; export default text; }
declare module '*.py' { const text: string; export default text; }
/** Tekst bundla shima hooków (`dist/dock-hook.cjs`) — wtyczka `embedShim` w `esbuild.config.mjs`. */
declare module "mc:dock-hook-shim" { const text: string; export default text; }
/** Skrypt strony okna (`src/window-page/app.ts`) — wtyczka `embedWindow` w `esbuild.config.mjs`. */
declare module "mc:window-js" { const text: string; export default text; }
