export interface LoaderConfig {
  widgetKind?: "tenant" | "organization";
  tenantPublicId: string;
  organizationPublicId?: string;
  assistantPublicId?: string;
  widgetToken: string;
  platformOrigin: string;
  framePath: string;
}

export interface ViewportSnapshot {
  width: number;
  height: number;
  layout: "phone" | "tablet" | "desktop";
  canHover: boolean;
}

export interface FrameBox {
  width: number;
  height: number;
  top?: number | null;
  bottom?: number | null;
  left?: number | null;
  right?: number | null;
}

export interface PlacementRegion {
  left: number;
  top: number;
  right: number;
  bottom: number;
  kind?: "clearance" | "protected";
  priority?: "soft" | "hard";
  target?: string;
}

export interface PlacementCandidate {
  box: FrameBox;
  hidden: boolean;
  rank?: number;
}

export interface WidgetApi {
  matches(config?: Partial<LoaderConfig>): boolean;
  isMounted(): boolean;
  refresh(): void;
  open(): void;
  close(): void;
  destroy(): void;
}

declare global {
  interface Window {
    AgenticAssistantPlatformVeWidget?: WidgetApi | null;
    __AgenticAssistantPlatformVeHistoryPatched?: boolean;
  }
}
