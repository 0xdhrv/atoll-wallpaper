import type { ItemKind } from "@/lib/atoll/desktop";

// Generic file-type glyphs drawn in a 64 × 64 box.

function Folder() {
  return (
    <svg viewBox="0 0 64 64" aria-hidden="true" className="size-full">
      <path d="M6 16a4 4 0 0 1 4-4h14l5 5h25a4 4 0 0 1 4 4v4H6z" fill="#5BAEEA" />
      <rect x="6" y="21" width="52" height="33" rx="4" fill="#7CC3F5" />
      <rect x="6" y="21" width="52" height="3" fill="#A9DAFB" opacity="0.8" />
    </svg>
  );
}

function Page({ children, fold = "#E4E4E7" }: { children?: React.ReactNode; fold?: string }) {
  return (
    <svg viewBox="0 0 64 64" aria-hidden="true" className="size-full">
      <path d="M14 6h26l12 12v38a2 2 0 0 1-2 2H14a2 2 0 0 1-2-2V8a2 2 0 0 1 2-2z" fill="#FAFAFA" />
      <path d="M40 6v10a2 2 0 0 0 2 2h10z" fill={fold} />
      {children}
    </svg>
  );
}

function Picture() {
  return (
    <svg viewBox="0 0 64 64" aria-hidden="true" className="size-full">
      <rect x="6" y="12" width="52" height="40" rx="3" fill="#FAFAFA" />
      <rect x="9" y="15" width="46" height="34" rx="1.5" fill="#8FD0F0" />
      <path d="M9 41l12-12 9 9 7-6 18 15v2H9z" fill="#4E9F5E" />
      <circle cx="44" cy="23" r="4" fill="#FCE38A" />
    </svg>
  );
}

function App() {
  return (
    <svg viewBox="0 0 64 64" aria-hidden="true" className="size-full">
      <rect x="8" y="8" width="48" height="48" rx="12" fill="#0F6170" />
      <path
        d="M8 40c8-5 16-5 24 0s16 5 24 0v4a12 12 0 0 1-12 12H20A12 12 0 0 1 8 44z"
        fill="#2B97A8"
      />
      <ellipse cx="32" cy="34" rx="13" ry="6" fill="#F2DFAE" />
      <ellipse cx="32" cy="32" rx="8" ry="3.5" fill="#6DBE6A" />
    </svg>
  );
}

function Disk() {
  return (
    <svg viewBox="0 0 64 64" aria-hidden="true" className="size-full">
      <rect x="6" y="18" width="52" height="30" rx="5" fill="#D4D4D8" />
      <rect x="6" y="36" width="52" height="12" rx="5" fill="#A1A1AA" />
      <rect x="6" y="34" width="52" height="4" fill="#A1A1AA" />
      <circle cx="49" cy="42" r="2" fill="#4ADE80" />
      <path d="M12 42h22" stroke="#71717A" strokeWidth="2" strokeLinecap="round" />
    </svg>
  );
}

export function DesktopIcon({ kind }: { kind: ItemKind }) {
  switch (kind) {
    case "app":
      return <App />;
    case "disk":
      return <Disk />;
    case "alias":
      return (
        <div className="relative size-full">
          <Folder />
          <svg viewBox="0 0 64 64" aria-hidden="true" className="absolute inset-0 size-full">
            <rect x="8" y="40" width="14" height="14" rx="2" fill="#FAFAFA" />
            <path
              d="M12 50l6-6m-4 0h4v4"
              stroke="#18181B"
              strokeWidth="2"
              strokeLinecap="round"
              strokeLinejoin="round"
              fill="none"
            />
          </svg>
        </div>
      );
    case "folder":
      return <Folder />;
    case "image":
      return <Picture />;
    case "pdf":
      return (
        <Page>
          <rect x="12" y="38" width="28" height="11" rx="2" fill="#E5484D" />
          <text x="26" y="46.5" textAnchor="middle" fontSize="8" fontWeight="700" fill="#fff">
            PDF
          </text>
        </Page>
      );
    case "archive":
      return (
        <Page>
          <path d="M30 6h4v4h-4zm-4 4h4v4h-4zm4 4h4v4h-4zm-4 4h4v4h-4z" fill="#A1A1AA" />
          <rect x="25" y="24" width="10" height="9" rx="2" fill="#71717A" />
        </Page>
      );
    case "doc":
      return (
        <Page>
          <path
            d="M20 28h24M20 34h24M20 40h24M20 46h16"
            stroke="#A1A1AA"
            strokeWidth="2"
            strokeLinecap="round"
          />
        </Page>
      );
  }
}
