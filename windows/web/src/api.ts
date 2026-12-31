import type { AppRule, ArtifactsPreview, FullState, GeneralRule } from './types';

async function request<T>(path: string, init?: RequestInit): Promise<T> {
  const res = await fetch(path, {
    ...init,
    headers: {
      ...(init?.body ? { 'Content-Type': 'application/json' } : {}),
      ...(init?.headers ?? {}),
    },
  });
  const text = await res.text();
  let data: any = null;
  try {
    data = text ? JSON.parse(text) : null;
  } catch {
    data = text;
  }
  if (!res.ok) {
    const msg = data?.error || (typeof data === 'string' && data) || `HTTP ${res.status}`;
    throw new Error(msg);
  }
  return data as T;
}

export const api = {
  getState: () => request<FullState>('/api/state'),
  previewArtifacts: () => request<ArtifactsPreview>('/api/artifacts/preview'),
  openDataDir: () => request<{ ok: boolean }>('/api/open-data-dir', { method: 'POST' }),
  clearStatus: (scope: 'rule' | 'probe') =>
    request<FullState>('/api/status/clear', { method: 'POST', body: JSON.stringify({ scope }) }),
  validateRule: (kind: 'app' | 'general', payload: AppRule | GeneralRule) =>
    request<{ valid: boolean; errors: string[] }>('/api/rules/validate', {
      method: 'POST',
      body: JSON.stringify(kind === 'app' ? { kind, app: payload } : { kind, general: payload }),
    }),

  refreshController: (showStatus = false) =>
    request<FullState>('/api/controller/refresh', { method: 'POST', body: JSON.stringify({ showStatus }) }),
  updateControllerSettings: (url: string, secret: string) =>
    request<FullState>('/api/controller/settings', { method: 'POST', body: JSON.stringify({ url, secret }) }),
  syncControllerFromFlClash: () =>
    request<FullState>('/api/controller/sync-from-flclash', { method: 'POST' }),
  toggleCloseAffected: (enabled: boolean) =>
    request<FullState>('/api/controller/close-affected-toggle', { method: 'POST', body: JSON.stringify({ enabled }) }),
  setFindProcessMode: (mode: 'always' | 'strict' | 'off') =>
    request<FullState>('/api/controller/find-process-mode', { method: 'POST', body: JSON.stringify({ mode }) }),

  apply: () => request<FullState>('/api/apply', { method: 'POST' }),
  expandSlotsAndRebind: () => request<FullState>('/api/expand-slots-and-rebind', { method: 'POST' }),
  autoBind: () => request<FullState>('/api/autobind', { method: 'POST' }),
  unbind: () => request<FullState>('/api/unbind', { method: 'POST' }),

  refreshApps: () => request<FullState>('/api/apps/refresh', { method: 'POST' }),
  pickPath: (kind: 'file' | 'folder') =>
    request<{ paths: string[]; cancelled: boolean }>('/api/dialog/pick-path', {
      method: 'POST',
      body: JSON.stringify({ kind }),
    }),
  addAppRulesFromPaths: (paths: string[], target: string, matchMode?: string) =>
    request<FullState>('/api/rules/app/from-paths', {
      method: 'POST',
      body: JSON.stringify({ paths, target, matchMode: matchMode ?? '' }),
    }),

  addAppRule: (rule: AppRule) =>
    request<FullState>('/api/rules/app', { method: 'POST', body: JSON.stringify(rule) }),
  addAppRulesBatch: (rules: AppRule[]) =>
    request<FullState>('/api/rules/app/batch', { method: 'POST', body: JSON.stringify({ rules }) }),
  updateAppRule: (rule: AppRule) =>
    request<FullState>(`/api/rules/app/${encodeURIComponent(rule.id)}`, { method: 'PUT', body: JSON.stringify(rule) }),
  deleteAppRule: (id: string) =>
    request<FullState>(`/api/rules/app/${encodeURIComponent(id)}`, { method: 'DELETE' }),
  toggleAppRule: (id: string) =>
    request<FullState>(`/api/rules/app/${encodeURIComponent(id)}/toggle`, { method: 'POST' }),

  addGeneralRule: (rule: GeneralRule) =>
    request<FullState>('/api/rules/general', { method: 'POST', body: JSON.stringify(rule) }),
  updateGeneralRule: (rule: GeneralRule) =>
    request<FullState>(`/api/rules/general/${encodeURIComponent(rule.id)}`, { method: 'PUT', body: JSON.stringify(rule) }),
  deleteGeneralRule: (id: string) =>
    request<FullState>(`/api/rules/general/${encodeURIComponent(id)}`, { method: 'DELETE' }),
  toggleGeneralRule: (id: string) =>
    request<FullState>(`/api/rules/general/${encodeURIComponent(id)}/toggle`, { method: 'POST' }),

  undoDelete: () => request<FullState>('/api/rules/undo', { method: 'POST' }),
  applyPreset: (name: 'tailscale' | 'easytier' | 'lan' | 'quic') =>
    request<FullState>(`/api/presets/${name}`, { method: 'POST' }),
  moveBucket: (target: string, delta: number) =>
    request<FullState>('/api/buckets/move', { method: 'POST', body: JSON.stringify({ target, delta }) }),

  importConfig: async (jsonText: string) =>
    request<FullState>('/api/config/import', { method: 'POST', body: jsonText }),

  refreshConnections: () => request<FullState['rule']['connections']>('/api/connections'),
  closeConnection: (id: string) =>
    request<FullState>(`/api/connections/${encodeURIComponent(id)}`, { method: 'DELETE' }),
  closeAllConnections: () => request<FullState>('/api/connections', { method: 'DELETE' }),

  probeRefresh: () => request<FullState>('/api/probe/refresh', { method: 'POST' }),
  probeDrift: () => request<FullState>('/api/probe/drift', { method: 'POST' }),
  probeAI: () => request<FullState>('/api/probe/ai', { method: 'POST' }),
  probeDetailed: () => request<FullState>('/api/probe/detailed', { method: 'POST' }),
  probeBatch: (nodes: string[], detailed: boolean) =>
    request<FullState>('/api/probe/batch', { method: 'POST', body: JSON.stringify({ nodes, detailed }) }),
  probeCancel: () => request<FullState>('/api/probe/cancel', { method: 'POST' }),
  probeClearCache: () => request<FullState>('/api/probe/cache/clear', { method: 'POST' }),
  probeReloadConfig: () => request<FullState>('/api/probe/config/reload', { method: 'POST' }),
  probeResetConfig: () => request<FullState>('/api/probe/config/reset', { method: 'POST' }),
  probeSetProxyOverride: (proxyURL: string) =>
    request<FullState>('/api/probe/proxy-override', { method: 'POST', body: JSON.stringify({ proxyURL }) }),
  probeDownloadEngine: () => request<FullState>('/api/probe/engine/download', { method: 'POST' }),
  probeRollbackEngine: () => request<FullState>('/api/probe/engine/rollback', { method: 'POST' }),
  probeSetCustomEnginePath: (path: string) =>
    request<FullState>('/api/probe/engine/custom-path', { method: 'POST', body: JSON.stringify({ path }) }),
};
