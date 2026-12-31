import type { AppMatchMode, AppRule, GeneralRule, GeneralRuleAction, NodeBucketEntryState, SubConditionKind } from './types';

export const BUILT_IN_TARGETS = ['REJECT-DROP', 'REJECT', 'DIRECT'];

export const BUILT_IN_PROVIDER_IDS: Record<string, string> = {
  'REJECT-DROP': 'frm-reject-drop',
  REJECT: 'frm-reject',
  DIRECT: 'frm-direct',
};

export const APP_MATCH_MODES: Array<{ value: AppMatchMode; label: string; short: string }> = [
  { value: 'PROCESS-PATH-WILDCARD', label: '整包/目录路径通配（推荐）', short: '整包' },
  { value: 'PROCESS-NAME', label: '进程名精确匹配', short: '进程名' },
  { value: 'PROCESS-PATH', label: '完整路径精确匹配', short: '路径' },
  { value: 'PROCESS-NAME-WILDCARD', label: '进程名通配', short: '名称通配' },
  { value: 'PROCESS-NAME-REGEX', label: '进程名正则', short: '名称正则' },
  { value: 'PROCESS-PATH-REGEX', label: '路径正则', short: '路径正则' },
];

export const SUB_CONDITION_KINDS: Array<{ value: SubConditionKind; label: string; placeholder: string; noResolve: boolean }> = [
  { value: 'DOMAIN', label: '域名精确', placeholder: 'example.com', noResolve: false },
  { value: 'DOMAIN-SUFFIX', label: '域名后缀', placeholder: 'openai.com', noResolve: false },
  { value: 'DOMAIN-KEYWORD', label: '域名关键字', placeholder: 'google', noResolve: false },
  { value: 'IP-CIDR', label: 'IPv4 网段', placeholder: '100.64.0.0/10', noResolve: true },
  { value: 'IP-CIDR6', label: 'IPv6 网段', placeholder: '::/0', noResolve: true },
  { value: 'DST-PORT', label: '目标端口', placeholder: '443', noResolve: false },
  { value: 'NETWORK', label: '传输协议', placeholder: 'UDP', noResolve: false },
];

export const GENERAL_CATEGORIES: Array<{ key: 'domain' | 'ip' | 'portAndLogic'; label: string }> = [
  { key: 'domain', label: '域名规则' },
  { key: 'ip', label: 'IP / 网段规则' },
  { key: 'portAndLogic', label: '端口 / 协议 / 复合' },
];

export const GENERAL_ACTIONS: Array<{
  value: GeneralRuleAction;
  category: 'domain' | 'ip' | 'portAndLogic';
  placeholder: string;
  supportsNoResolve: boolean;
  supportsSrc: boolean;
}> = [
  { value: 'DOMAIN', category: 'domain', placeholder: 'example.com', supportsNoResolve: false, supportsSrc: false },
  { value: 'DOMAIN-SUFFIX', category: 'domain', placeholder: 'github.com', supportsNoResolve: false, supportsSrc: false },
  { value: 'DOMAIN-KEYWORD', category: 'domain', placeholder: 'openai', supportsNoResolve: false, supportsSrc: false },
  { value: 'DOMAIN-WILDCARD', category: 'domain', placeholder: '*.example.com', supportsNoResolve: false, supportsSrc: false },
  { value: 'DOMAIN-REGEX', category: 'domain', placeholder: '^.+\\.example\\.com$', supportsNoResolve: false, supportsSrc: false },
  { value: 'GEOSITE', category: 'domain', placeholder: 'private', supportsNoResolve: false, supportsSrc: false },
  { value: 'IP-CIDR', category: 'ip', placeholder: '100.64.0.0/10', supportsNoResolve: true, supportsSrc: true },
  { value: 'IP-CIDR6', category: 'ip', placeholder: 'fd7a:115c:a1e0::/48', supportsNoResolve: true, supportsSrc: true },
  { value: 'IP-ASN', category: 'ip', placeholder: '13335', supportsNoResolve: true, supportsSrc: true },
  { value: 'GEOIP', category: 'ip', placeholder: 'LAN', supportsNoResolve: true, supportsSrc: true },
  { value: 'SRC-IP-CIDR', category: 'ip', placeholder: '192.168.1.0/24', supportsNoResolve: true, supportsSrc: false },
  { value: 'DST-PORT', category: 'portAndLogic', placeholder: '443', supportsNoResolve: false, supportsSrc: false },
  { value: 'SRC-PORT', category: 'portAndLogic', placeholder: '53', supportsNoResolve: false, supportsSrc: false },
  { value: 'NETWORK', category: 'portAndLogic', placeholder: 'UDP', supportsNoResolve: false, supportsSrc: false },
  { value: 'AND', category: 'portAndLogic', placeholder: '((NETWORK,UDP),(DST-PORT,443))', supportsNoResolve: false, supportsSrc: false },
  { value: 'OR', category: 'portAndLogic', placeholder: '((DST-PORT,80),(DST-PORT,443))', supportsNoResolve: false, supportsSrc: false },
  { value: 'NOT', category: 'portAndLogic', placeholder: '((DST-PORT,53))', supportsNoResolve: false, supportsSrc: false },
];

export function fnv1a32Hex(str: string): string {
  const bytes = new TextEncoder().encode(str);
  let hash = 0x811c9dc5;
  for (let i = 0; i < bytes.length; i++) {
    hash ^= bytes[i];
    hash = Math.imul(hash, 0x01000193) >>> 0;
  }
  return ('00000000' + (hash >>> 0).toString(16)).slice(-8);
}

export function providerIdForTarget(target: string): string {
  const trimmed = target.trim();
  const builtIn = BUILT_IN_PROVIDER_IDS[trimmed.toUpperCase()];
  if (builtIn) return builtIn;
  return `frm-g-${fnv1a32Hex(trimmed)}`;
}

export function classicalRuleLineForApp(rule: AppRule): string {
  const content = rule.content.trim();
  if (!content) return '';
  const base = `${rule.matchMode},${content}`;
  const validSubs = (rule.subConditions || []).filter((c) => c.value.trim() !== '');
  if (validSubs.length === 0) return base;
  const parts = [`(${base})`];
  for (const c of validSubs) {
    const meta = SUB_CONDITION_KINDS.find((k) => k.value === c.kind);
    let inner = `${c.kind},${c.value.trim()}`;
    if (meta?.noResolve && c.noResolve) inner += ',no-resolve';
    parts.push(c.negated ? `(NOT,((${inner})))` : `(${inner})`);
  }
  return `AND,(${parts.join(',')})`;
}

export function classicalRuleLineForGeneral(rule: GeneralRule): string {
  const content = rule.content.trim();
  if (!content) return '';
  const meta = GENERAL_ACTIONS.find((a) => a.value === rule.action);
  const parts = [rule.action, content];
  if (meta?.supportsSrc && rule.src) parts.push('src');
  if (meta?.supportsNoResolve && rule.noResolve) parts.push('no-resolve');
  return parts.join(',');
}

export function cleanPastedPathJS(raw: string): string {
  let s = raw.trim();
  while (s.length >= 2) {
    if ((s.startsWith('"') && s.endsWith('"')) || (s.startsWith("'") && s.endsWith("'"))) {
      s = s.slice(1, -1).trim();
      continue;
    }
    break;
  }
  return s;
}

export function inferDisplayNameFromPath(p: string): string {
  const trimmed = p.replace(/[\\/]+$/, '');
  const parts = trimmed.split(/[\\/]/).filter((seg) => seg && !seg.includes('*') && !seg.includes('?'));
  const last = parts[parts.length - 1] || trimmed;
  return last.replace(/\.(exe|app)$/i, '');
}

export function newId(): string {
  if (typeof crypto !== 'undefined' && typeof crypto.randomUUID === 'function') {
    return crypto.randomUUID();
  }
  return 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, (c) => {
    const r = (Math.random() * 16) | 0;
    const v = c === 'x' ? r : (r & 0x3) | 0x8;
    return v.toString(16);
  });
}

export function relativeTime(iso?: string): string {
  if (!iso) return '—';
  const ts = new Date(iso).getTime();
  if (Number.isNaN(ts)) return '—';
  const elapsed = Math.max(0, (Date.now() - ts) / 1000);
  if (elapsed < 60) return '刚刚';
  if (elapsed < 3600) return `${Math.floor(elapsed / 60)} 分钟前`;
  if (elapsed < 86400) return `${Math.floor(elapsed / 3600)} 小时前`;
  return `${Math.floor(elapsed / 86400)} 天前`;
}

export function fullTimeLabel(iso?: string): string {
  if (!iso) return '—';
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return '—';
  const rel = relativeTime(iso);
  const now = new Date();
  const sameDay =
    d.getFullYear() === now.getFullYear() &&
    d.getMonth() === now.getMonth() &&
    d.getDate() === now.getDate();
  const pad = (n: number) => String(n).padStart(2, '0');
  const clock = sameDay
    ? `${pad(d.getHours())}:${pad(d.getMinutes())}:${pad(d.getSeconds())}`
    : `${pad(d.getMonth() + 1)}-${pad(d.getDate())} ${pad(d.getHours())}:${pad(d.getMinutes())}`;
  return `${rel} (${clock})`;
}

export function isStale(iso?: string): boolean {
  if (!iso) return false;
  const ts = new Date(iso).getTime();
  if (Number.isNaN(ts)) return false;
  return Date.now() - ts > 30 * 60 * 1000;
}

export function formatBytes(bytes: number): string {
  if (!bytes || bytes <= 0) return '0 B';
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`;
  if (bytes < 1024 * 1024 * 1024) return `${(bytes / 1024 / 1024).toFixed(1)} MB`;
  return `${(bytes / 1024 / 1024 / 1024).toFixed(2)} GB`;
}

const INFO_KEYWORDS = [
  '剩余流量', '套餐到期', '到期：', '到期:', '官网', '网址', '直连地址',
  'tg群', 'telegram群', '电报', '邀请好友', '返佣', '无法使用', '请升级',
  '只有新加坡', '流量重置', '距离下次重置', '更新订阅',
];

export function isLikelyInfoNode(name: string): boolean {
  const lower = name.toLowerCase();
  return INFO_KEYWORDS.some((kw) => lower.includes(kw));
}

export function entryHealth(entry?: NodeBucketEntryState): 'idle' | 'probing' | 'healthy' | 'drifted' | 'issue' | 'failed' {
  if (!entry) return 'idle';
  if (entry.isProbingDrift || entry.isProbingAI) return 'probing';
  const r = entry.driftReport;
  if (r) {
    if (!r.items.some((i) => i.succeeded)) return 'failed';
    if (r.isGoogleRestrictedToCN || r.hasCrossRegionSplitRouting) return 'issue';
    if (r.hasSplitRouting || r.hasRegionDrift) return 'drifted';
    return 'healthy';
  }
  if (entry.errorMessage) return 'failed';
  return 'idle';
}

export function dotStates(entry?: NodeBucketEntryState): { split: string; google: string; gemini: string } {
  const r = entry?.driftReport;
  let split = 'unknown';
  if (r && r.items.some((i) => i.succeeded)) {
    split = !r.hasSplitRouting ? 'ok' : r.hasCrossRegionSplitRouting ? 'bad' : 'warn';
  }
  let google = 'unknown';
  const gItem = r?.items.find((i) => i.kind === 'googleTermsCountry');
  if (gItem?.succeeded) {
    const label = (gItem.rawCountryLabel || '').toLowerCase();
    if ((gItem.countryCode || '').toUpperCase() === 'CN' || label.includes('china') || label.includes('中国')) {
      google = 'bad';
    } else {
      google = gItem.isDrifted ? 'warn' : 'ok';
    }
  }
  let gemini = 'unknown';
  const aiGem = entry?.aiResults?.find((x) => x.name.toLowerCase().includes('gemini'));
  if (aiGem) {
    if (aiGem.status === 'banned' || aiGem.status === 'no') gemini = 'bad';
    else if (aiGem.status === 'yes') {
      gemini = r?.baselineCountry && aiGem.region && r.baselineCountry.toUpperCase() !== aiGem.region.toUpperCase() ? 'warn' : 'ok';
    } else if (aiGem.status === 'restricted' || aiGem.status === 'rateLimited') {
      gemini = 'warn';
    }
  }
  if (gemini === 'unknown') {
    const gemItem = r?.items.find((i) => i.kind === 'geminiRegion');
    if (gemItem) {
      gemini = !gemItem.succeeded ? 'bad' : gemItem.isDrifted ? 'warn' : 'ok';
    }
  }
  return { split, google, gemini };
}

export function aiStatusDisplayName(status: string): string {
  switch (status) {
    case 'yes': return '可用';
    case 'no': return '不可用';
    case 'banned': return '已封禁';
    case 'restricted': return '受限';
    case 'rateLimited': return '限流 (429)';
    case 'networkError': return '网络错误';
    default: return '未知';
  }
}
