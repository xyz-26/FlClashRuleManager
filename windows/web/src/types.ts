export type AppMatchMode =
  | 'PROCESS-PATH-WILDCARD'
  | 'PROCESS-NAME'
  | 'PROCESS-PATH'
  | 'PROCESS-NAME-WILDCARD'
  | 'PROCESS-NAME-REGEX'
  | 'PROCESS-PATH-REGEX';

export type SubConditionKind =
  | 'DOMAIN'
  | 'DOMAIN-SUFFIX'
  | 'DOMAIN-KEYWORD'
  | 'IP-CIDR'
  | 'IP-CIDR6'
  | 'DST-PORT'
  | 'NETWORK';

export interface AppSubCondition {
  id: string;
  kind: SubConditionKind;
  value: string;
  negated: boolean;
  noResolve: boolean;
}

export interface AppRule {
  id: string;
  displayName: string;
  appBundlePath?: string;
  matchMode: AppMatchMode;
  content: string;
  target: string;
  enabled: boolean;
  note: string;
  subConditions: AppSubCondition[];
}

export type GeneralRuleAction =
  | 'DOMAIN'
  | 'DOMAIN-SUFFIX'
  | 'DOMAIN-KEYWORD'
  | 'DOMAIN-WILDCARD'
  | 'DOMAIN-REGEX'
  | 'GEOSITE'
  | 'IP-CIDR'
  | 'IP-CIDR6'
  | 'IP-ASN'
  | 'GEOIP'
  | 'SRC-IP-CIDR'
  | 'DST-PORT'
  | 'SRC-PORT'
  | 'NETWORK'
  | 'AND'
  | 'OR'
  | 'NOT';

export interface GeneralRule {
  id: string;
  action: GeneralRuleAction;
  content: string;
  target: string;
  noResolve: boolean;
  src: boolean;
  enabled: boolean;
  note: string;
}

export interface PersistedConfig {
  controllerURL: string;
  controllerSecret: string;
  bucketOrder: string[];
  appRules: AppRule[];
  generalRules: GeneralRule[];
  closeAffectedConnectionsOnApply: boolean;
  probeProxyOverride: string;
  unlockTestsCustomPath: string;
  unlockTestsCustomDownloadURL: string;
  nodeSlotCount: number;
  nodeSlotAssignments: Record<string, number>;
}

export interface AppChildProcess {
  name: string;
  executableName: string;
  executablePath: string;
  pids: number[];
  parentPid: number;
  parentName: string;
  isRunning: boolean;
  hasWindow: boolean;
}

export interface InstalledApp {
  id: string;
  name: string;
  bundlePath: string;
  bundleIdentifier?: string;
  executableName?: string;
  executablePath?: string;
  wildcardPath: string;
  isRunning: boolean;
  source: string;
  isSharedDirectory?: boolean;
  hasWindow?: boolean;
  runningProcessCount?: number;
  childProcesses?: AppChildProcess[];
}

export interface RunningProcessEntry {
  id: string;
  name: string;
  executableName: string;
  executablePath: string;
  appRoot: string;
  isSharedDirectory: boolean;
  pids: number[];
  parentPid: number;
  parentName: string;
  hasWindow: boolean;
  isSystemNoise: boolean;
  children: AppChildProcess[];
}

export interface ClashConnection {
  id: string;
  process: string;
  processPath: string;
  network: string;
  host: string;
  destinationIP: string;
  destinationPort: string;
  rule: string;
  rulePayload: string;
  chains: string[];
  uploadBytes: number;
  downloadBytes: number;
}

export interface RuleProviderInfo {
  name: string;
  behavior: string;
  ruleCount: number;
  updatedAt?: string;
}

export interface ProxyGroupDetail {
  name: string;
  type: string;
  now?: string;
  all: string[];
}

export interface ClashRuntimeInfo {
  mode: string;
  findProcessMode?: string;
  mixedPort: number;
  httpPort: number;
  socksPort: number;
  activeExitChain: string[];
  activeNodeName: string;
}

export type DriftProbeKind = 'cloudflareTrace' | 'googleTermsCountry' | 'geminiRegion';

export interface DriftProbeItemResult {
  id: string;
  name: string;
  url: string;
  kind: DriftProbeKind;
  succeeded: boolean;
  httpStatus?: number;
  latencyMs: number;
  egressIP?: string;
  countryCode?: string;
  rawCountryLabel?: string;
  colo?: string;
  warp?: string;
  isBaseline: boolean;
  isSplitRouted: boolean;
  isDrifted: boolean;
  errorMessage?: string;
}

export interface DriftDiagnosisSummary {
  checkedAt: string;
  proxyURL: string;
  activeNodeName: string;
  activeMode: string;
  baselineIP?: string;
  baselineCountry?: string;
  hasSplitRouting: boolean;
  hasCrossRegionSplitRouting: boolean;
  splitEgressIPs: string[];
  isGoogleRestrictedToCN: boolean;
  hasRegionDrift: boolean;
  distinctCountries: string[];
  headline: string;
  items: DriftProbeItemResult[];
}

export type AIVendorProbeStatus =
  | 'yes'
  | 'no'
  | 'banned'
  | 'restricted'
  | 'rateLimited'
  | 'networkError'
  | 'unknown';

export interface AIVendorProbeResult {
  id: string;
  name: string;
  status: AIVendorProbeStatus;
  region?: string;
  unlockType?: string;
  info?: string;
  error?: string;
  ipVersion?: string;
}

export interface ExternalEngineStatus {
  isInstalled: boolean;
  resolvedPath?: string;
  source: 'managedTools' | 'systemPath' | 'customPath' | 'notInstalled';
  versionText?: string;
  hasBackup: boolean;
  architecture: string;
  defaultDownloadURL: string;
}

export interface NodeBucketEntryState {
  nodeName: string;
  isCurrentActive: boolean;
  isProbingDrift: boolean;
  isProbingAI: boolean;
  driftReport?: DriftDiagnosisSummary;
  aiResults: AIVendorProbeResult[];
  aiEnvelopeError?: string;
  aiCheckedAt?: string;
  errorMessage?: string;
}

export interface RuleStoreSnapshot {
  config: PersistedConfig;
  installedApps: InstalledApp[];
  runningProcesses: RunningProcessEntry[];
  availableProxyGroups: string[];
  availableNodes: string[];
  allTargets: string[];
  mountedProviders: RuleProviderInfo[];
  mountedSlotCount: number;
  overflowSingleNodeTargets: string[];
  unmountedRuleTargets: string[];
  conflictingAppRuleIds: string[];
  isControllerConnected: boolean;
  controllerVersion: string;
  connections: ClashConnection[];
  hasUnsavedChanges: boolean;
  isApplying: boolean;
  isBinding: boolean;
  isRefreshingController: boolean;
  statusMessage: string;
  statusIsError: boolean;
  canUndoDelete: boolean;
  dataDirectory: string;
  flClashDataDirectory: string;
  rulesFilePath: string;
  rulesetsDirectory: string;
  bridgeScriptPath: string;
}

export interface NodeProbeStoreSnapshot {
  runtimeInfo?: ClashRuntimeInfo;
  driftConfig: { schemaVersion: number; probes: Array<{ id: string; name: string; kind: DriftProbeKind; url: string; isBaseline: boolean; enabled: boolean }> };
  driftReport?: DriftDiagnosisSummary;
  aiResults: AIVendorProbeResult[];
  aiCheckedAt?: string;
  aiEnvelopeError?: string;
  engineStatus: ExternalEngineStatus;
  proxyGroupDetails: ProxyGroupDetail[];
  availableProbeSlotIndices: number[];
  silentProbeListenersReady: boolean;
  bucketEntries: Record<string, NodeBucketEntryState>;
  isRunningBucketBatch: boolean;
  bucketCompletedCount: number;
  bucketTotalCount: number;
  isRefreshingRuntime: boolean;
  isRunningDrift: boolean;
  isRunningAI: boolean;
  isDownloadingEngine: boolean;
  statusMessage: string;
  statusIsError: boolean;
  cachedNodeCount: number;
  driftConfigFilePath: string;
}

export interface FullState {
  version: string;
  platform: string;
  arch: string;
  rule: RuleStoreSnapshot;
  probe: NodeProbeStoreSnapshot;
}

export interface ArtifactsPreview {
  bridgeScriptPath: string;
  bridgeScript: string;
  rulesets: Record<string, string>;
}

export type TabKey = 'overview' | 'appRules' | 'generalRules' | 'connections' | 'nodeProbe' | 'settings';
