import React, { useEffect, useMemo, useRef, useState } from 'react';
import {
  Activity,
  AlertTriangle,
  CheckCircle2,
  ChevronDown,
  ChevronRight,
  Cpu,
  Download,
  GitBranch,
  Globe,
  Play,
  RefreshCw,
  RotateCcw,
  Search,
  Settings,
  Sparkles,
  Trash2,
  X,
} from 'lucide-react';
import type { FullState, NodeBucketEntryState } from '../types';
import { api } from '../api';
import {
  aiStatusDisplayName,
  dotStates,
  entryHealth,
  fullTimeLabel,
  isLikelyInfoNode,
  isStale,
  relativeTime,
} from '../utils';
import { ProbeDot, SmallBadge } from '../components/Badge';

interface Props {
  state: FullState;
  scope: string;
  onScopeChange: (s: string) => void;
  onStateChange: (next: FullState) => void;
  onError: (msg: string) => void;
  onRequestAutoBind: () => void;
}

const BUILT_INS = new Set(['DIRECT', 'REJECT', 'REJECT-DROP', 'PASS', 'COMPATIBLE']);

function healthDotClass(health: string): string {
  switch (health) {
    case 'healthy': return 'bg-emerald-500';
    case 'drifted': return 'bg-orange-500';
    case 'issue': return 'bg-red-500';
    case 'failed': return 'bg-neutral-400';
    case 'probing': return 'bg-[#007aff]';
    default: return 'bg-neutral-300';
  }
}

export function NodeProbePage({ state, scope, onScopeChange, onStateChange, onError, onRequestAutoBind }: Props) {
  const { rule, probe } = state;
  const [mode, setMode] = useState<'quick' | 'detailed'>('quick');
  const [bucketFilter, setBucketFilter] = useState<'all' | 'healthy' | 'issues'>('all');
  const [aiFilter, setAIFilter] = useState<'all' | 'issues' | 'healthy'>('all');
  const [bucketSearch, setBucketSearch] = useState('');
  const [expandedNodes, setExpandedNodes] = useState<Set<string>>(new Set());
  const [showAdvanced, setShowAdvanced] = useState(false);
  const [proxyDraft, setProxyDraft] = useState(rule.config.probeProxyOverride || '');
  const [customEngineDraft, setCustomEngineDraft] = useState(rule.config.unlockTestsCustomPath || '');
  const [pendingDownloadThenRun, setPendingDownloadThenRun] = useState(false);
  const popRef = useRef<HTMLDivElement>(null);

  useEffect(() => {
    setProxyDraft(rule.config.probeProxyOverride || '');
  }, [rule.config.probeProxyOverride]);

  useEffect(() => {
    setCustomEngineDraft(rule.config.unlockTestsCustomPath || '');
  }, [rule.config.unlockTestsCustomPath]);

  useEffect(() => {
    if (!showAdvanced) return;
    const onDown = (e: MouseEvent) => {
      if (popRef.current && !popRef.current.contains(e.target as Node)) setShowAdvanced(false);
    };
    document.addEventListener('mousedown', onDown);
    return () => document.removeEventListener('mousedown', onDown);
  }, [showAdvanced]);

  // If user clicked "下载并检测", start the probe automatically once download finishes cleanly.
  useEffect(() => {
    if (!pendingDownloadThenRun || probe.isDownloadingEngine) return;
    setPendingDownloadThenRun(false);
    if (!probe.engineStatus.isInstalled) return;
    if (scope === '__current__') {
      api.probeDetailed().then(onStateChange).catch((e: any) => onError(e.message));
    } else if (probe.silentProbeListenersReady && filteredBucketNodes.length > 0) {
      api
        .probeBatch(
          filteredBucketNodes.map((n) => n.name),
          true
        )
        .then(onStateChange)
        .catch((e: any) => onError(e.message));
    }
  }, [pendingDownloadThenRun, probe.isDownloadingEngine, probe.engineStatus.isInstalled, probe.silentProbeListenersReady, scope]);

  const isBucketScope = scope !== '__current__';
  const groupNameSet = useMemo(() => new Set(probe.proxyGroupDetails.map((g) => g.name)), [probe.proxyGroupDetails]);

  const scopeNodes = useMemo(() => {
    if (scope === '__current__') {
      return probe.runtimeInfo?.activeNodeName ? [{ name: probe.runtimeInfo.activeNodeName, isActive: true }] : [];
    }
    if (scope === '__used_slots__') {
      return Object.keys(rule.config.nodeSlotAssignments || {}).map((name) => ({ name, isActive: true }));
    }
    const group = probe.proxyGroupDetails.find((g) => g.name === scope);
    if (!group) return [];
    const seen = new Set<string>();
    const out: Array<{ name: string; isActive: boolean }> = [];
    for (const item of group.all) {
      if (BUILT_INS.has(item.toUpperCase())) continue;
      if (groupNameSet.has(item)) continue;
      if (item.startsWith('FRM-Slot-') || item.startsWith('FRM-Probe-')) continue;
      if (isLikelyInfoNode(item)) continue;
      if (seen.has(item)) continue;
      seen.add(item);
      out.push({ name: item, isActive: item === group.now });
    }
    return out;
  }, [scope, probe.runtimeInfo, probe.proxyGroupDetails, rule.config.nodeSlotAssignments, groupNameSet]);

  const filteredBucketNodes = useMemo(() => {
    const q = bucketSearch.trim().toLowerCase();
    return scopeNodes.filter((item) => {
      if (q && !item.name.toLowerCase().includes(q)) return false;
      if (bucketFilter === 'all') return true;
      const health = entryHealth(probe.bucketEntries[item.name]);
      if (bucketFilter === 'healthy') return health === 'healthy';
      return health === 'issue' || health === 'drifted' || health === 'failed';
    });
  }, [scopeNodes, bucketSearch, bucketFilter, probe.bucketEntries]);

  const filteredAIResults = useMemo(() => {
    if (aiFilter === 'all') return probe.aiResults;
    if (aiFilter === 'healthy') return probe.aiResults.filter((r) => r.status === 'yes');
    return probe.aiResults.filter((r) => r.status !== 'yes');
  }, [probe.aiResults, aiFilter]);

  const isRunning = isBucketScope
    ? probe.isRunningBucketBatch
    : mode === 'quick'
      ? probe.isRunningDrift
      : probe.isRunningDrift || probe.isRunningAI;

  const call = async (fn: () => Promise<FullState>) => {
    try {
      onStateChange(await fn());
    } catch (e: any) {
      onError(e.message);
    }
  };

  const toggleExpand = (name: string) => {
    setExpandedNodes((prev) => {
      const next = new Set(prev);
      if (next.has(name)) next.delete(name);
      else next.add(name);
      return next;
    });
  };

  const testedCount = scopeNodes.filter((n) => {
    const e = probe.bucketEntries[n.name];
    return Boolean(e && (e.driftReport || (e.aiResults && e.aiResults.length > 0) || e.errorMessage));
  }).length;
  const healthyCount = scopeNodes.filter((n) => entryHealth(probe.bucketEntries[n.name]) === 'healthy').length;

  const currentModeLabel = (raw?: string) => {
    if (!raw) return '';
    const l = raw.toLowerCase();
    return l === 'global' ? '全局' : l === 'rule' ? '规则' : l === 'direct' ? '直连' : raw.toUpperCase();
  };

  return (
    <div className="space-y-3.5">
      {/* Unified Top Bar matching NodeProbeView.swift */}
      <div className="groupbox flex flex-wrap items-center gap-3">
        <div className="min-w-0 flex-1 space-y-0.5">
          <div className="flex flex-wrap items-center gap-2">
            <Activity className="h-4 w-4 shrink-0 text-[#007aff]" />
            <select
              className="rounded-md border border-transparent bg-transparent py-0.5 pr-1 text-[14px] font-semibold text-neutral-900 hover:bg-black/[0.04] focus:outline-none"
              value={scope}
              onChange={(e) => onScopeChange(e.target.value)}
            >
              <option value="__current__">当前出口</option>
              {probe.proxyGroupDetails.map((g) => (
                <option key={g.name} value={g.name}>策略组：{g.name}</option>
              ))}
              {Object.keys(rule.config.nodeSlotAssignments || {}).length > 0 && (
                <option value="__used_slots__">已绑定单节点</option>
              )}
            </select>

            {!isBucketScope && probe.runtimeInfo?.mode && (
              <SmallBadge
                text={currentModeLabel(probe.runtimeInfo.mode)}
                tone={probe.runtimeInfo.mode.toLowerCase() === 'global' ? 'purple' : 'blue'}
              />
            )}
          </div>

          <div className="truncate pl-6 text-[11px] text-neutral-500">
            {!rule.isControllerConnected ? (
              <span className="text-orange-600">未连接 FlClash，当前使用默认本地代理</span>
            ) : !isBucketScope ? (
              probe.runtimeInfo?.activeNodeName || '未检测到当前节点'
            ) : (
              `共 ${scopeNodes.length} 个节点${probe.silentProbeListenersReady ? ' · 后台无感检测' : ''}`
            )}
          </div>
        </div>

        {/* Segmented 快速 | 详细 */}
        <div className="segmented" title="快速模式检查分流与地区漂移；详细模式额外检测 14+ 家 AI 服务">
          <button type="button" className={mode === 'quick' ? 'active' : ''} onClick={() => setMode('quick')}>
            快速
          </button>
          <button type="button" className={mode === 'detailed' ? 'active' : ''} onClick={() => setMode('detailed')}>
            详细
          </button>
        </div>

        {/* Single Smart Primary Button */}
        {isRunning ? (
          <button type="button" className="btn" onClick={() => call(() => api.probeCancel())}>
            <span className="inline-block h-3 w-3 animate-spin rounded-full border-2 border-[#007aff] border-t-transparent" />
            <span>{isBucketScope ? `取消 (${probe.bucketCompletedCount}/${probe.bucketTotalCount})` : '取消'}</span>
          </button>
        ) : mode === 'detailed' && !probe.engineStatus.isInstalled ? (
          <button
            type="button"
            className="btn-primary"
            disabled={probe.isDownloadingEngine}
            onClick={() => {
              setPendingDownloadThenRun(true);
              call(() => api.probeDownloadEngine());
            }}
          >
            <Download className="h-3.5 w-3.5" />
            <span>{probe.isDownloadingEngine ? '下载中...' : '下载并检测'}</span>
          </button>
        ) : isBucketScope ? (
          <button
            type="button"
            className="btn-primary"
            disabled={!probe.silentProbeListenersReady || filteredBucketNodes.length === 0 || probe.isDownloadingEngine}
            onClick={() => call(() => api.probeBatch(filteredBucketNodes.map((n) => n.name), mode === 'detailed'))}
          >
            <Play className="h-3 w-3 fill-current" />
            <span>开始检测</span>
          </button>
        ) : (
          <button
            type="button"
            className="btn-primary"
            disabled={probe.isDownloadingEngine}
            onClick={() => call(() => (mode === 'quick' ? api.probeDrift() : api.probeDetailed()))}
          >
            <Play className="h-3 w-3 fill-current" />
            <span>开始检测</span>
          </button>
        )}

        {/* Gear Popover */}
        <div ref={popRef} className="relative">
          <button type="button" className="btn" title="高级设置" onClick={() => setShowAdvanced((v) => !v)}>
            <Settings className="h-3.5 w-3.5" />
          </button>

          {showAdvanced && (
            <div className="absolute right-0 top-9 z-40 w-[330px] space-y-3 rounded-xl border border-black/[0.12] bg-white p-3.5 shadow-2xl">
              <div className="space-y-1.5">
                <div className="flex items-center justify-between">
                  <span className="text-[11px] font-semibold text-neutral-700">详细检测组件 (UnlockTests)</span>
                  <SmallBadge
                    text={probe.engineStatus.isInstalled ? `已就绪 ${probe.engineStatus.versionText || ''}` : '未安装'}
                    tone={probe.engineStatus.isInstalled ? 'green' : 'gray'}
                  />
                </div>
                <div className="flex flex-wrap gap-1.5">
                  <button
                    type="button"
                    className="btn btn-sm"
                    disabled={probe.isDownloadingEngine}
                    onClick={() => call(() => api.probeDownloadEngine())}
                  >
                    <Download className="h-3 w-3" />
                    {probe.isDownloadingEngine ? '下载中...' : probe.engineStatus.isInstalled ? '更新组件' : '下载组件'}
                  </button>
                  {probe.engineStatus.hasBackup && (
                    <button type="button" className="btn btn-sm" onClick={() => call(() => api.probeRollbackEngine())}>
                      <RotateCcw className="h-3 w-3" /> 回滚旧版
                    </button>
                  )}
                </div>
                <div className="flex gap-1.5">
                  <input
                    className="input font-mono text-[11px]"
                    placeholder="自定义 ut.exe 路径（可选）"
                    value={customEngineDraft}
                    onChange={(e) => setCustomEngineDraft(e.target.value)}
                  />
                  <button type="button" className="btn btn-sm shrink-0" onClick={() => call(() => api.probeSetCustomEnginePath(customEngineDraft))}>
                    应用
                  </button>
                </div>
              </div>

              <div className="h-px bg-black/[0.06]" />

              <div className="space-y-1.5">
                <div className="text-[11px] font-semibold text-neutral-700">检测代理覆盖（留空自动读 FlClash）</div>
                <div className="flex gap-1.5">
                  <input
                    className="input font-mono text-[11px]"
                    placeholder="http://127.0.0.1:7890"
                    value={proxyDraft}
                    onChange={(e) => setProxyDraft(e.target.value)}
                  />
                  <button type="button" className="btn btn-sm shrink-0" onClick={() => call(() => api.probeSetProxyOverride(proxyDraft))}>
                    保存
                  </button>
                </div>
              </div>

              <div className="h-px bg-black/[0.06]" />

              <div className="flex flex-wrap gap-1.5">
                <button type="button" className="btn btn-sm" onClick={() => call(() => api.probeReloadConfig())}>
                  重载规则文件
                </button>
                <button type="button" className="btn btn-sm" onClick={() => call(() => api.probeResetConfig())}>
                  恢复默认
                </button>
                <button type="button" className="btn-danger btn-sm" onClick={() => call(() => api.probeClearCache())}>
                  <Trash2 className="h-3 w-3" /> 清缓存 ({probe.cachedNodeCount})
                </button>
              </div>
            </div>
          )}
        </div>
      </div>

      {/* Probe Status Banner */}
      {probe.statusMessage && (
        <div
          className={`flex items-center gap-2 rounded-lg px-3 py-2 text-[12px] ${
            probe.statusIsError ? 'bg-orange-500/[0.11] text-orange-900' : 'bg-emerald-500/[0.11] text-emerald-900'
          }`}
        >
          {probe.statusIsError ? (
            <AlertTriangle className="h-4 w-4 shrink-0 text-orange-600" />
          ) : (
            <CheckCircle2 className="h-4 w-4 shrink-0 text-emerald-600" />
          )}
          <span className="min-w-0 flex-1 truncate">{probe.statusMessage}</span>
          <button type="button" className="rounded p-0.5 text-neutral-500 hover:bg-black/5" onClick={() => call(() => api.clearStatus('probe'))}>
            <X className="h-3.5 w-3.5" />
          </button>
        </div>
      )}

      {/* Bucket Mode */}
      {isBucketScope ? (
        !probe.silentProbeListenersReady ? (
          <div className="groupbox flex flex-col items-center gap-2.5 py-7 text-center">
            <Activity className="h-8 w-8 text-teal-600" />
            <div className="text-[13px] font-semibold text-neutral-900">升级一次配置脚本，即可无感批量检测组内节点</div>
            <div className="max-w-md text-[11px] text-neutral-500">
              升级后可在后台并发检测每个节点的分流与地区情况，完全不影响当前上网。
            </div>
            <button type="button" className="btn-primary" disabled={rule.isBinding} onClick={onRequestAutoBind}>
              <Sparkles className="h-3.5 w-3.5" />
              {rule.isBinding ? '正在升级...' : '立即升级'}
            </button>
          </div>
        ) : (
          <div className="groupbox space-y-2.5">
            {/* Legend & Filter Bar matching NodeProbeView.swift */}
            <div className="flex flex-wrap items-center gap-3 text-[10px] text-neutral-500">
              <div className="flex items-center gap-2.5">
                <span className="flex items-center gap-1"><span className="h-[7px] w-[7px] rounded-full bg-emerald-500" /> 正常</span>
                <span className="flex items-center gap-1"><span className="h-[7px] w-[7px] rounded-full bg-orange-500" /> 同区分流/漂移</span>
                <span className="flex items-center gap-1"><span className="h-[7px] w-[7px] rounded-full bg-red-500" /> 受限/跨区分流</span>
                <span className="flex items-center gap-1"><span className="h-[7px] w-[7px] rounded-full bg-neutral-400" /> 未测/失败</span>
              </div>
              <div className="h-3 w-px bg-black/[0.1]" />
              <div className="flex items-center gap-2.5">
                <span className="flex items-center gap-1"><GitBranch className="h-2.5 w-2.5" /> 分流</span>
                <span className="flex items-center gap-1"><Globe className="h-2.5 w-2.5" /> Google</span>
                <span className="flex items-center gap-1"><Sparkles className="h-2.5 w-2.5" /> Gemini</span>
                {mode === 'detailed' && <span className="flex items-center gap-1"><Cpu className="h-2.5 w-2.5" /> AI 可用</span>}
              </div>
              <div className="flex-1" />
              <span className="text-[11px]">已测 {testedCount}/{scopeNodes.length} · 正常 {healthyCount}</span>
            </div>

            <div className="flex flex-wrap items-center gap-2">
              <div className="relative w-full max-w-[260px]">
                <Search className="pointer-events-none absolute left-2.5 top-[6px] h-3.5 w-3.5 text-neutral-400" />
                <input
                  className="input py-0.5 pl-8"
                  placeholder="筛选节点（如：美国 / 日本）"
                  value={bucketSearch}
                  onChange={(e) => setBucketSearch(e.target.value)}
                />
              </div>

              <div className="segmented">
                {(['all', 'healthy', 'issues'] as const).map((f) => (
                  <button key={f} type="button" className={bucketFilter === f ? 'active' : ''} onClick={() => setBucketFilter(f)}>
                    {f === 'all' ? '全部' : f === 'healthy' ? '正常' : '异常'}
                  </button>
                ))}
              </div>

              <div className="flex-1" />
              {expandedNodes.size > 0 && (
                <button type="button" className="btn btn-sm" onClick={() => setExpandedNodes(new Set())}>
                  全部收起
                </button>
              )}
            </div>

            <div className="h-px bg-black/[0.06]" />

            {filteredBucketNodes.length === 0 ? (
              <div className="py-6 text-center text-[12px] text-neutral-400">没有匹配的节点</div>
            ) : (
              <div className="divide-y divide-black/[0.05]">
                {filteredBucketNodes.map((item) => {
                  const entry = probe.bucketEntries[item.name];
                  const dots = dotStates(entry);
                  const health = entryHealth(entry);
                  const isExpanded = expandedNodes.has(item.name);
                  const latency = entry?.driftReport?.items.find((i) => i.isBaseline && i.succeeded)?.latencyMs;
                  const region = entry?.driftReport?.distinctCountries?.join('/');
                  const aiOkCount = entry?.aiResults?.filter((r) => r.status === 'yes').length;

                  return (
                    <div key={item.name}>
                      <div
                        className="flex cursor-pointer items-center gap-2.5 px-1 py-1.5 transition hover:bg-neutral-50/80"
                        onClick={() => toggleExpand(item.name)}
                      >
                        {isExpanded ? (
                          <ChevronDown className="h-3 w-3 shrink-0 text-neutral-400" />
                        ) : (
                          <ChevronRight className="h-3 w-3 shrink-0 text-neutral-400" />
                        )}

                        {health === 'probing' ? (
                          <span className="inline-block h-2.5 w-2.5 shrink-0 animate-spin rounded-full border-2 border-[#007aff] border-t-transparent" />
                        ) : (
                          <span className={`h-[9px] w-[9px] shrink-0 rounded-full ${healthDotClass(health)}`} />
                        )}

                        <span className={`min-w-0 flex-1 truncate text-[12px] ${item.isActive ? 'font-semibold text-neutral-900' : 'text-neutral-800'}`}>
                          {item.name}
                        </span>

                        {item.isActive && <SmallBadge text="当前" tone="blue" />}

                        {/* Compact icon+dot indicators matching macOS */}
                        <div className="hidden items-center gap-3 sm:flex">
                          <span className="flex items-center gap-1" title="分流一致性">
                            <GitBranch className="h-2.5 w-2.5 text-neutral-400" />
                            <ProbeDot state={dots.split} title="分流" />
                          </span>
                          <span className="flex items-center gap-1" title="Google 归属地区">
                            <Globe className="h-2.5 w-2.5 text-neutral-400" />
                            <ProbeDot state={dots.google} title="Google" />
                          </span>
                          <span className="flex items-center gap-1" title="Gemini 识别地区">
                            <Sparkles className="h-2.5 w-2.5 text-neutral-400" />
                            <ProbeDot state={dots.gemini} title="Gemini" />
                          </span>
                          {entry?.aiResults && entry.aiResults.length > 0 ? (
                            <span className="flex w-[46px] items-center gap-1 font-mono text-[10px] text-neutral-600" title="AI 服务可用数">
                              <Cpu className="h-2.5 w-2.5 text-neutral-400" />
                              {aiOkCount}/{entry.aiResults.length}
                            </span>
                          ) : mode === 'detailed' ? (
                            <span className="w-[46px]" />
                          ) : null}
                        </div>

                        <div className="w-[50px] text-center">
                          {region ? (
                            <SmallBadge text={region} tone={health === 'healthy' ? 'green' : health === 'drifted' ? 'orange' : 'red'} />
                          ) : (
                            <span className="text-[11px] text-neutral-300">—</span>
                          )}
                        </div>

                        <span className="w-[52px] text-right font-mono text-[11px] text-neutral-500">
                          {latency !== undefined ? `${latency} ms` : '—'}
                        </span>

                        <button
                          type="button"
                          className="btn-ghost"
                          disabled={probe.isRunningBucketBatch || !probe.silentProbeListenersReady}
                          title="单独检测此节点"
                          onClick={(e) => {
                            e.stopPropagation();
                            call(() => api.probeBatch([item.name], mode === 'detailed'));
                          }}
                        >
                          <RefreshCw className="h-3 w-3" />
                        </button>
                      </div>

                      {isExpanded && <NodeDetailDrawer entry={entry} />}
                    </div>
                  );
                })}
              </div>
            )}
          </div>
        )
      ) : (
        /* Current Exit Mode: Summary + Quick Grid + Optional Detailed AI Grid */
        <div className="space-y-3.5">
          {probe.driftReport && (
            <div className="groupbox space-y-2">
              <div className="flex flex-wrap items-center gap-2">
                <span
                  className={`h-[9px] w-[9px] rounded-full ${
                    !probe.driftReport.items.some((i) => i.succeeded)
                      ? 'bg-neutral-400'
                      : probe.driftReport.isGoogleRestrictedToCN || probe.driftReport.hasCrossRegionSplitRouting
                        ? 'bg-red-500'
                        : probe.driftReport.hasSplitRouting || probe.driftReport.hasRegionDrift
                          ? 'bg-orange-500'
                          : 'bg-emerald-500'
                  }`}
                />
                <span className="text-[13px] font-semibold text-neutral-900">{probe.driftReport.headline}</span>
                <div className="flex-1" />
                <span className="text-[11px] text-neutral-500">最后检测：{fullTimeLabel(probe.driftReport.checkedAt)}</span>
                {isStale(probe.driftReport.checkedAt) && <SmallBadge text="缓存较旧" tone="orange" />}
              </div>
              <div className="flex flex-wrap items-center gap-1.5">
                <SmallBadge text={`主出口 ${probe.driftReport.baselineIP || '-'} (${probe.driftReport.baselineCountry || '-'})`} tone="blue" />
                {probe.driftReport.hasCrossRegionSplitRouting ? (
                  <SmallBadge text={`跨区分流 ${probe.driftReport.splitEgressIPs.join(', ')}`} tone="red" />
                ) : probe.driftReport.hasSplitRouting ? (
                  <SmallBadge text={`同区分流 ${probe.driftReport.splitEgressIPs.join(', ')}`} tone="orange" />
                ) : (
                  <SmallBadge text="出口一致" tone="green" />
                )}
                {probe.driftReport.isGoogleRestrictedToCN && <SmallBadge text="Google 识别为 CN" tone="red" />}
                {probe.aiCheckedAt && probe.aiResults.length > 0 && (
                  <SmallBadge text={`AI ${relativeTime(probe.aiCheckedAt)}`} tone={isStale(probe.aiCheckedAt) ? 'orange' : 'gray'} />
                )}
              </div>
            </div>
          )}

          {/* Quick mode probe cards */}
          <div className="groupbox space-y-2.5">
            <div className="text-[12px] font-semibold text-neutral-900">分流与地区一致性（快速）</div>
            {probe.driftReport ? (
              <div className="grid grid-cols-1 gap-2 sm:grid-cols-2 lg:grid-cols-3">
                {probe.driftReport.items.map((it) => (
                  <div key={it.id} className="rounded-md border border-black/[0.07] bg-neutral-50/60 px-3 py-2">
                    <div className="flex items-center gap-2">
                      <span
                        className={`h-2 w-2 shrink-0 rounded-full ${
                          !it.succeeded ? 'bg-neutral-400' : it.isDrifted ? 'bg-orange-500' : 'bg-emerald-500'
                        }`}
                      />
                      <span className="min-w-0 flex-1 truncate text-[12px] font-medium text-neutral-800">{it.name}</span>
                      <span className="font-mono text-[10px] text-neutral-400">{it.latencyMs} ms</span>
                    </div>
                    <div className="mt-1 truncate pl-4 font-mono text-[11px] text-neutral-600">
                      {it.succeeded ? `${it.countryCode || '-'} ${it.egressIP || ''}${it.colo ? ` · ${it.colo}` : ''}` : it.errorMessage || '失败'}
                    </div>
                  </div>
                ))}
              </div>
            ) : (
              <div className="py-5 text-center text-[12px] text-neutral-400">
                点击右上角「开始检测」检测当前出口节点的分流与地区一致性。
              </div>
            )}
          </div>

          {/* Detailed AI vendor mode */}
          {mode === 'detailed' && (
            <div className="groupbox space-y-2.5">
              <div className="flex flex-wrap items-center justify-between gap-2">
                <div className="flex items-center gap-2">
                  <span className="text-[12px] font-semibold text-neutral-900">AI 服务解锁检测（UnlockTests）</span>
                  {probe.aiCheckedAt && <span className="text-[11px] text-neutral-400">{fullTimeLabel(probe.aiCheckedAt)}</span>}
                </div>
                {probe.aiResults.length > 0 && (
                  <div className="segmented">
                    <button type="button" className={aiFilter === 'all' ? 'active' : ''} onClick={() => setAIFilter('all')}>
                      全部
                    </button>
                    <button type="button" className={aiFilter === 'issues' ? 'active' : ''} onClick={() => setAIFilter('issues')}>
                      仅异常
                    </button>
                    <button type="button" className={aiFilter === 'healthy' ? 'active' : ''} onClick={() => setAIFilter('healthy')}>
                      仅可用
                    </button>
                  </div>
                )}
              </div>

              {filteredAIResults.length > 0 ? (
                <div className="grid grid-cols-1 gap-2 sm:grid-cols-2 lg:grid-cols-4">
                  {filteredAIResults.map((ai) => (
                    <div key={ai.id} className="rounded-md border border-black/[0.07] bg-neutral-50/60 px-3 py-2">
                      <div className="flex items-center justify-between gap-2">
                        <span className="truncate text-[12px] font-medium text-neutral-800">{ai.name}</span>
                        <SmallBadge
                          text={aiStatusDisplayName(ai.status)}
                          tone={ai.status === 'yes' ? 'green' : ai.status === 'banned' || ai.status === 'no' ? 'red' : 'orange'}
                        />
                      </div>
                      {(ai.region || ai.unlockType || ai.error) && (
                        <div className="mt-1 truncate text-[10px] text-neutral-500">
                          {[ai.region, ai.unlockType, ai.error].filter(Boolean).join(' · ')}
                        </div>
                      )}
                    </div>
                  ))}
                </div>
              ) : (
                <div className="py-5 text-center text-[12px] text-neutral-400">
                  {probe.engineStatus.isInstalled ? '点击右上角「开始检测」执行详细 AI 解锁检测。' : '点击右上角「下载并检测」一键获取 UnlockTests 组件并检测。'}
                </div>
              )}
            </div>
          )}
        </div>
      )}

      <div className="px-1 text-[10px] text-neutral-400">
        详细检测引擎来自开源项目 oneclickvirt/UnlockTests（Apache-2.0），所有缓存仅保存在本机，启动时不会自动发起任何外网请求。
      </div>
    </div>
  );
}

function NodeDetailDrawer({ entry }: { entry?: NodeBucketEntryState }) {
  return (
    <div className="mb-2 ml-6 space-y-2 rounded-lg border border-black/[0.06] bg-neutral-50/80 p-3 text-[11px]">
      {entry?.driftReport ? (
        <>
          <div className="flex flex-wrap items-center gap-2">
            <span className="font-medium text-neutral-800">{entry.driftReport.headline}</span>
            <div className="flex-1" />
            <span className="text-neutral-400">最后检测：{fullTimeLabel(entry.driftReport.checkedAt)}</span>
            {isStale(entry.driftReport.checkedAt) && <SmallBadge text="缓存较旧" tone="orange" />}
          </div>
          <div className="grid grid-cols-1 gap-1.5 sm:grid-cols-2 lg:grid-cols-3">
            {entry.driftReport.items.map((it) => (
              <div key={it.id} className="flex items-center justify-between gap-2 rounded border border-black/[0.06] bg-white px-2.5 py-1">
                <span className="truncate font-medium text-neutral-700">{it.name}</span>
                <span
                  className={`shrink-0 font-mono ${
                    !it.succeeded ? 'text-neutral-400' : it.isDrifted ? 'text-orange-600' : 'text-emerald-600'
                  }`}
                >
                  {it.succeeded ? `${it.countryCode || ''} ${it.egressIP || ''} · ${it.latencyMs}ms` : it.errorMessage || '失败'}
                </span>
              </div>
            ))}
          </div>
        </>
      ) : (
        <div className="text-neutral-400">暂无快速检测缓存记录。</div>
      )}

      {entry?.aiResults && entry.aiResults.length > 0 && (
        <div className="space-y-1">
          <div className="font-semibold text-neutral-600">AI 服务详细检测</div>
          <div className="grid grid-cols-1 gap-1.5 sm:grid-cols-2 lg:grid-cols-4">
            {entry.aiResults.map((ai) => (
              <div key={ai.id} className="flex items-center justify-between gap-2 rounded border border-black/[0.06] bg-white px-2.5 py-1">
                <span className="truncate text-neutral-700">{ai.name}</span>
                <SmallBadge
                  text={ai.region ? `${aiStatusDisplayName(ai.status)} (${ai.region})` : aiStatusDisplayName(ai.status)}
                  tone={ai.status === 'yes' ? 'green' : ai.status === 'banned' || ai.status === 'no' ? 'red' : 'orange'}
                />
              </div>
            ))}
          </div>
        </div>
      )}

      {entry?.errorMessage && <div className="text-red-600">错误：{entry.errorMessage}</div>}
    </div>
  );
}
