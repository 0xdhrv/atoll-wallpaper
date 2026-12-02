// Theme data, copied from Atoll/Themes/*.json. Keep in sync with the app.

export type GeneratorKind = "shore" | "canopy" | "clearing";
export type ThemeStyle = "painted" | "ink" | "dunes";
export type VisitorKind =
  | "kayak"
  | "kiteFlier"
  | "duck"
  | "birds"
  | "sailboat"
  | "petals"
  | "seal"
  | "koi"
  | "butterflies"
  | "leaves"
  | "tumbleweed"
  | "turtle"
  | "cat";
export type DecorationKind =
  | "rock"
  | "lilyPad"
  | "iceberg"
  | "coral"
  | "flower"
  | "cactus"
  | "palm"
  | "reed"
  | "yarn"
  | "pawPrints";

export interface PaletteHex {
  plate: string;
  edge: string;
  line: string;
  near: string;
  far: string;
  accent: string;
  shadow: string;
}

export interface Bands {
  plate: number;
  line: number;
  near: number;
}

export interface ThemeDefinition {
  id: string;
  name: string;
  generator: GeneratorKind;
  priority: "P0" | "P1" | "P2";
  palette: PaletteHex;
  dusk?: PaletteHex;
  bands: Bands;
  visitor?: VisitorKind;
  style: ThemeStyle;
  decorations: DecorationKind[];
}

const STANDARD_BANDS: Bands = { plate: -12, line: 8, near: 60 };

type ThemeInput = Omit<ThemeDefinition, "bands" | "style" | "decorations"> &
  Partial<Pick<ThemeDefinition, "bands" | "style" | "decorations">>;

const define = (t: ThemeInput): ThemeDefinition => ({
  bands: STANDARD_BANDS,
  style: "painted",
  decorations: [],
  ...t,
});

const ALL: ThemeDefinition[] = [
  define({
    id: "beach",
    name: "Beach",
    generator: "shore",
    priority: "P0",
    visitor: "kayak",
    decorations: ["rock", "palm"],
    palette: {
      plate: "#8E6F45",
      edge: "#C2A77A",
      line: "#F6FAF8",
      near: "#7ED8D2",
      far: "#1FA2B5",
      accent: "#FFFFFF",
      shadow: "#0F6170",
    },
    dusk: {
      plate: "#6E5638",
      edge: "#8C7350",
      line: "#D9E4EA",
      near: "#3F8FA0",
      far: "#1B4F6E",
      accent: "#FFE2A8",
      shadow: "#0B2A3E",
    },
  }),
  define({
    id: "meadow",
    name: "Meadow",
    generator: "canopy",
    priority: "P0",
    visitor: "kiteFlier",
    decorations: ["flower"],
    palette: {
      plate: "#627189",
      edge: "#8A98AF",
      line: "#D3DBE7",
      near: "#72A54D",
      far: "#5C903D",
      accent: "#8DBE5E",
      shadow: "#2E4A22",
    },
    dusk: {
      plate: "#4E5A70",
      edge: "#66728A",
      line: "#A9B4C6",
      near: "#3F6A3A",
      far: "#2F5530",
      accent: "#5E8A4A",
      shadow: "#16261A",
    },
  }),
  define({
    id: "cat-nap",
    name: "Cat Nap",
    generator: "canopy",
    priority: "P1",
    visitor: "cat",
    decorations: ["yarn", "pawPrints", "flower"],
    palette: {
      plate: "#7A5876",
      edge: "#9E7C99",
      line: "#EFE2EA",
      near: "#A3C26E",
      far: "#8CAE5B",
      accent: "#EBD57E",
      shadow: "#3F4D25",
    },
    dusk: {
      plate: "#5A4060",
      edge: "#75597A",
      line: "#C4B2C6",
      near: "#4F6B3E",
      far: "#3E5A33",
      accent: "#8A8A55",
      shadow: "#1A2416",
    },
  }),
  define({
    id: "arctic",
    name: "Arctic",
    generator: "shore",
    priority: "P1",
    visitor: "seal",
    decorations: ["iceberg", "rock"],
    palette: {
      plate: "#56708A",
      edge: "#9FB6CC",
      line: "#F4F9FC",
      near: "#6FA9C9",
      far: "#1F5D86",
      accent: "#FFFFFF",
      shadow: "#0E2E48",
    },
  }),
  define({
    id: "coral-reef",
    name: "Coral Reef",
    generator: "shore",
    priority: "P1",
    visitor: "turtle",
    decorations: ["coral", "rock"],
    bands: { plate: -12, line: 8, near: 90 },
    palette: {
      plate: "#8A6A4A",
      edge: "#CDB48A",
      line: "#FFFFFF",
      near: "#5FE0D6",
      far: "#1B8FB0",
      accent: "#FFE9A8",
      shadow: "#0B4E66",
    },
  }),
  define({
    id: "koi-pond",
    name: "Koi Pond",
    generator: "shore",
    priority: "P1",
    visitor: "koi",
    decorations: ["lilyPad", "reed", "rock"],
    bands: { plate: -12, line: 6, near: 50 },
    palette: {
      plate: "#5B6B57",
      edge: "#7C8A6E",
      line: "#DDE8D2",
      near: "#3E7A6A",
      far: "#24574C",
      accent: "#F2E6B8",
      shadow: "#102A24",
    },
  }),
  define({
    id: "lake",
    name: "Lake",
    generator: "shore",
    priority: "P1",
    visitor: "duck",
    decorations: ["reed", "lilyPad"],
    palette: {
      plate: "#4F7A3A",
      edge: "#6E9450",
      line: "#A9C98A",
      near: "#2F5E4C",
      far: "#1E4436",
      accent: "#CFE8D0",
      shadow: "#102A20",
    },
  }),
  define({
    id: "lavender",
    name: "Lavender",
    generator: "canopy",
    priority: "P1",
    visitor: "butterflies",
    decorations: ["flower"],
    palette: {
      plate: "#66658F",
      edge: "#8C8BB0",
      line: "#DAD8EE",
      near: "#8E7BC0",
      far: "#6E5BA6",
      accent: "#B6A5E0",
      shadow: "#2F2550",
    },
  }),
  define({
    id: "maldives",
    name: "Maldives",
    generator: "shore",
    priority: "P1",
    decorations: ["coral"],
    bands: { plate: -12, line: 8, near: 110 },
    palette: {
      plate: "#837058",
      edge: "#D9CDB4",
      line: "#FFFFFF",
      near: "#A6ECE4",
      far: "#5CCBCF",
      accent: "#FFFFFF",
      shadow: "#2E8E98",
    },
  }),
  define({
    id: "ocean",
    name: "Ocean",
    generator: "shore",
    priority: "P1",
    visitor: "sailboat",
    decorations: ["rock"],
    palette: {
      plate: "#6E6458",
      edge: "#8A7F70",
      line: "#E6EEF2",
      near: "#2C6FA8",
      far: "#123E7A",
      accent: "#CFE3F5",
      shadow: "#0A2448",
    },
  }),
  define({
    id: "sky",
    name: "Sky",
    generator: "canopy",
    priority: "P1",
    visitor: "birds",
    palette: {
      plate: "#5F7194",
      edge: "#8293B3",
      line: "#DCE5F2",
      near: "#86BDEB",
      far: "#4E8FD6",
      accent: "#B5D8F7",
      shadow: "#3A6EA8",
    },
    dusk: {
      plate: "#4A5677",
      edge: "#626F90",
      line: "#B7C2D8",
      near: "#5E6FA8",
      far: "#2E3A72",
      accent: "#F2B48A",
      shadow: "#1C2350",
    },
  }),
  define({
    id: "autumn",
    name: "Autumn",
    generator: "clearing",
    priority: "P2",
    visitor: "leaves",
    palette: {
      plate: "#5F5E33",
      edge: "#7A7845",
      line: "#4A2410",
      near: "#D9822B",
      far: "#B5471F",
      accent: "#F2C14E",
      shadow: "#3B1A0C",
    },
  }),
  define({
    id: "desert",
    name: "Desert",
    generator: "clearing",
    priority: "P2",
    style: "dunes",
    visitor: "tumbleweed",
    decorations: ["cactus", "rock"],
    palette: {
      plate: "#86603D",
      edge: "#9C744C",
      line: "#6B4526",
      near: "#E2B77A",
      far: "#C98E52",
      accent: "#F3D9A6",
      shadow: "#8A5A30",
    },
  }),
  define({
    id: "forest",
    name: "Forest",
    generator: "clearing",
    priority: "P2",
    palette: {
      plate: "#4E7B36",
      edge: "#5E8A42",
      line: "#1D3316",
      near: "#2F5A27",
      far: "#1F4420",
      accent: "#4A7A38",
      shadow: "#0F2210",
    },
  }),
  define({
    id: "hand-drawn",
    name: "Hand-drawn",
    generator: "shore",
    priority: "P2",
    style: "ink",
    decorations: ["rock"],
    palette: {
      plate: "#7F6B4F",
      edge: "#9C8564",
      line: "#2A2622",
      near: "#ECE5D2",
      far: "#E4DBC3",
      accent: "#3A342C",
      shadow: "#2A2622",
    },
  }),
  define({
    id: "pink-forest",
    name: "Pink Forest",
    generator: "clearing",
    priority: "P2",
    visitor: "petals",
    palette: {
      plate: "#557F3E",
      edge: "#66904A",
      line: "#6E2E4E",
      near: "#D98BB0",
      far: "#C46A98",
      accent: "#F6C6DA",
      shadow: "#4A1E35",
    },
  }),
];

const PRIORITY = { P0: 0, P1: 1, P2: 2 } as const;

/** Every theme, in the app's menu order: priority, then name. */
export const THEMES: readonly ThemeDefinition[] = ALL.toSorted(
  (a, b) => PRIORITY[a.priority] - PRIORITY[b.priority] || a.name.localeCompare(b.name),
);

export function themeById(id: string): ThemeDefinition {
  return THEMES.find((t) => t.id === id) ?? THEMES[0]!;
}

export const GENERATOR_LABEL: Record<GeneratorKind, string> = {
  shore: "Shore",
  canopy: "Canopy",
  clearing: "Clearing",
};

export const VISITOR_LABEL: Record<VisitorKind, string> = {
  kayak: "a kayak",
  kiteFlier: "a kite flier",
  duck: "a duck",
  birds: "a flock of birds",
  sailboat: "a sailboat",
  petals: "drifting petals",
  seal: "a seal",
  koi: "koi",
  butterflies: "butterflies",
  leaves: "falling leaves",
  tumbleweed: "a tumbleweed",
  turtle: "a sea turtle",
  cat: "a cat",
};
