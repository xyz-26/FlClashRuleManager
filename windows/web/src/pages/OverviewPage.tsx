import React, { useEffect } from 'react';
import {
  Activity,
  ChevronRight,
  LayoutGrid,
  ListChecks,
  Radio,
  Settings,
  Sparkles,
  Zap,
} from 'lucide-react';
import type { FullState, TabKey } from '../types';
import { api } from '../api';
import { fullTimeLabel, isStale, relativeTime } from '../utils';
import { SmallBadge } from '../components/Badge';

interface Props {
  state: FullState;
  onStateChange: React.Dispatch<React.SetStateAction<FullState | null>>;
  onNavigate: (tab: TabKey) => void;
  onNavigateProbeGroup: (groupName: string) => void;
  onRequestAutoBind: () => void;
  onApply: () => void;
  onQuickDrift: () => void;
}

export function OverviewPage({
  state,
  onStateChange,
  onNavigate,
  onNavigateProbeGroup,
  onRequestAutoBind,
  onApply,
  onQuickDrift,
}: Props) {
  const { rule, probe } = state;
  const enabledApp = rule.config.appRules.filter((r) => r.enabled).length;
  const enabledGen = rule.config.generalRules.filter((r) => r.enabled).length;
  const needsSetup = !rule.isControllerConnected || rule.mountedProviders.length === 0;
  const activeNode = probe.runtimeInfo?.activeNodeName || (rule.isControllerConnected ? '未检测到当前节点' : '等待连接 FlClash');

  useEffect(() => {
    if (!rule.isControllerConnected || rule.connections.length > 0) return;
    let cancelled = false;
    api
      .refreshConnections()
      .then((conns) => {
        if (!cancelled) {
          onStateChange((prev) => (prev ? { ...prev, rule: { ...prev.rule, connections: conns } } : prev));
        }
      })
      .catch(() => {});
    return () => {
      cancelled = true;
    };
  }, [rule.isControllerConnected, rule.connections.length, onStateChange]);

  const report = probe.driftReport;
  let exitTitle = '尚未检测';
  let exitDetail = '点击可快速查看分流与地区';
  let exitIconClass = 'text-neutral-400';
  if (probe.isRunningDrift || probe.isRunningAI) {
    exitTitle = '检测中...';
    exitDetail = '正在获取当前出口状态';
    exitIconClass = 'text-[#007aff]';
  } else if (report) {
    const rel = relativeTime(report.checkedAt);
    const stale = isStale(report.checkedAt) ? ' · 较旧' : '';
    if (!report.items.some((i) => i.succeeded)) {
      exitTitle = '检测失败';
      exitDetail = `${rel} · 请检查代理连接${stale}`;
      exitIconClass = 'text-neutral-400';
    } else if (report.isGoogleRestrictedToCN || report.hasCrossRegionSplitRouting) {
      exitTitle = '受限/跨区分流';
      exitDetail = `${rel} · ${report.distinctCountries.join(' / ')}${stale}`;
      exitIconClass = 'text-red-500';
    } else if (report.hasSplitRouting || report.hasRegionDrift) {
      exitTitle = '同区分流/漂移';
      exitDetail = `${rel} · ${report.baselineIP || '-'}${stale}`;
      exitIconClass = 'text-orange-500';
    } else {
      exitTitle = '正常一致';
      exitDetail = `${rel} · ${report.baselineIP || '-'}${stale}`;
      exitIconClass = 'text-emerald-600';
    }
  }

  const isHealthy = Boolean(
    report && !report.hasSplitRouting && !report.isGoogleRestrictedToCN && !report.hasRegionDrift && report.items.some((i) => i.succeeded)
  );
  const firstGroup = probe.proxyGroupDetails[0];

  return (
    <div className="space-y-3.5">
      {/* Hero Status Card */}
      <div className="groupbox flex flex-wrap items-center gap-3.5">
        <span className={`h-[11px] w-[11px] shrink-0 rounded-full ${needsSetup ? 'bg-orange-500' : 'bg-emerald-500'}`} />
        <div className="min-w-0 flex-1">
          <div className="flex items-center gap-2">
            <h2 className="text-[14px] font-semibold text-neutral-900">
              {rule.isControllerConnected
                ? `已连接 FlClash ${rule.controllerVersion ? `(${rule.controllerVersion})` : ''}`
                : '未连接到 FlClash'}
            </h2>
            {probe.runtimeInfo?.mode && (
              <SmallBadge
                text={
                  probe.runtimeInfo.mode.toLowerCase() === 'global'
                    ? '全局'
                    : probe.runtimeInfo.mode.toLowerCase() === 'rule'
                      ? '规则'
                      : probe.runtimeInfo.mode.toUpperCase()
                }
                tone={probe.runtimeInfo.mode.toLowerCase() === 'global' ? 'purple' : 'blue'}
              />
            )}
          </div>
          <p className="mt-0.5 truncate text-[12px] text-neutral-500">当前出口：{activeNode}</p>
        </div>

        <div className="flex items-center gap-2">
          {needsSetup ? (
            <button type="button" className="btn-primary px-3.5 py-1.5" disabled={rule.isBinding} onClick={onRequestAutoBind}>
              <Sparkles className="h-3.5 w-3.5" />
              {rule.isBinding ? '正在接入...' : '一键接入 FlClash'}
            </button>
          ) : (
            <>
              {rule.hasUnsavedChanges && (
                <button type="button" className="btn-primary" disabled={rule.isApplying} onClick={onApply}>
                  <Zap className="h-3.5 w-3.5 fill-current" />
                  应用并热更新
                </button>
              )}
              <button type="button" className="btn" disabled={probe.isRunningDrift} onClick={onQuickDrift}>
                <Activity className="h-3.5 w-3.5" />
                快速检测当前出口
              </button>
            </>
          )}
        </div>
      </div>

      {/* 4 Clickable Metric Cards */}
      <div className="grid grid-cols-1 gap-3 sm:grid-cols-2 lg:grid-cols-4">
        <MetricCard
          icon={<LayoutGrid className="h-3.5 w-3.5 text-[#007aff]" />}
          title="应用规则"
          value={String(enabledApp)}
          subtitle={`共 ${rule.config.appRules.length} 条 · 已启用 ${enabledApp} 条`}
          onClick={() => onNavigate('appRules')}
        />
        <MetricCard
          icon={<ListChecks className="h-3.5 w-3.5 text-indigo-600" />}
          title="通用规则"
          value={String(enabledGen)}
          subtitle={`共 ${rule.config.generalRules.length} 条 · 已启用 ${enabledGen} 条`}
          onClick={() => onNavigate('generalRules')}
        />
        <MetricCard
          icon={<Radio className="h-3.5 w-3.5 text-sky-600" />}
          title="实时连接"
          value={rule.isControllerConnected ? String(rule.connections.length) : '—'}
          subtitle={`${rule.availableProxyGroups.length} 个策略组 · ${rule.availableNodes.length} 个节点`}
          onClick={() => onNavigate('connections')}
        />
        <MetricCard
          icon={<Activity className={`h-3.5 w-3.5 ${exitIconClass}`} />}
          title="节点检测"
          value={exitTitle}
          subtitle={exitDetail}
          onClick={() => onNavigate('nodeProbe')}
        />
      </div>

      {/* Latest Node Health Card */}
      <div className="groupbox space-y-2.5">
        <div className="flex items-center justify-between">
          <h3 className="text-[12px] font-semibold text-neutral-900">最近一次节点检测</h3>
          <button type="button" className="btn btn-sm" onClick={() => onNavigate('nodeProbe')}>
            打开节点检测
          </button>
        </div>

        <div className="h-px bg-black/[0.06]" />

        {report ? (
          <div className="space-y-2">
            <div className="flex flex-wrap items-center gap-2">
              <span
                className={`h-[9px] w-[9px] shrink-0 rounded-full ${
                  isHealthy ? 'bg-emerald-500' : report.isGoogleRestrictedToCN || report.hasCrossRegionSplitRouting ? 'bg-red-500' : 'bg-orange-500'
                }`}
              />
              <span className="text-[12px] font-medium text-neutral-900">{report.headline}</span>
              <div className="flex-1" />
              <span className="text-[11px] text-neutral-500">最后检测：{fullTimeLabel(report.checkedAt)}</span>
              {isStale(report.checkedAt) && <SmallBadge text="缓存较旧" tone="orange" />}
            </div>

            <div className="flex flex-wrap items-center gap-1.5">
              <SmallBadge text={`主出口 ${report.baselineIP || '-'} (${report.baselineCountry || '-'})`} tone="blue" />
              {report.hasCrossRegionSplitRouting ? (
                <SmallBadge text={`跨区分流 ${report.splitEgressIPs.join(', ')}`} tone="red" />
              ) : report.hasSplitRouting ? (
                <SmallBadge text={`同区分流 ${report.splitEgressIPs.join(', ')}`} tone="orange" />
              ) : (
                <SmallBadge text="出口一致" tone="green" />
              )}
              {report.isGoogleRestrictedToCN && <SmallBadge text="Google 识别为 CN" tone="red" />}
              {probe.aiCheckedAt && probe.aiResults.length > 0 && (
                <SmallBadge
                  text={`AI ${relativeTime(probe.aiCheckedAt)}`}
                  tone={isStale(probe.aiCheckedAt) ? 'orange' : 'gray'}
                />
              )}
              <div className="flex-1" />
              <span className="truncate text-[11px] text-neutral-500">检测节点：{report.activeNodeName}</span>
            </div>
          </div>
        ) : (
          <div className="flex flex-wrap items-center gap-2 py-1">
            <span className="text-[12px] text-neutral-500">还未检测当前出口。可先快速检测单个出口，或直接进入策略组批量筛选。</span>
            <div className="flex-1" />
            <button type="button" className="btn btn-sm" disabled={probe.isRunningDrift} onClick={onQuickDrift}>
              立即快速检测
            </button>
            {firstGroup && (
              <button type="button" className="btn-primary btn-sm" onClick={() => onNavigateProbeGroup(firstGroup.name)}>
                去检测「{firstGroup.name}」
              </button>
            )}
          </div>
        )}
      </div>

      {/* Quick Actions single row */}
      <div className="groupbox flex flex-wrap items-center gap-2 py-2.5">
        <span className="text-[11px] font-semibold text-neutral-500">常用入口</span>
        <div className="flex-1" />
        <button type="button" className="btn btn-sm" onClick={() => onNavigate('appRules')}>
          <LayoutGrid className="h-3 w-3" /> 应用规则
        </button>
        <button type="button" className="btn btn-sm" onClick={() => onNavigate('generalRules')}>
          <ListChecks className="h-3 w-3" /> 通用规则
        </button>
        <button type="button" className="btn btn-sm" onClick={() => onNavigate('connections')}>
          <Radio className="h-3 w-3" /> 实时连接
        </button>
        <button type="button" className="btn btn-sm" onClick={() => onNavigate('nodeProbe')}>
          <Activity className="h-3 w-3" /> 节点检测
        </button>
        <button type="button" className="btn btn-sm" onClick={() => onNavigate('settings')}>
          <Settings className="h-3 w-3" /> 接入与设置
        </button>
      </div>
    </div>
  );
}

function MetricCard({
  icon,
  title,
  value,
  subtitle,
  onClick,
}: {
  icon: React.ReactNode;
  title: string;
  value: string;
  subtitle: string;
  onClick: () => void;
}) {
  return (
    <button
      type="button"
      onClick={onClick}
      className="groupbox group flex flex-col gap-1.5 p-3 text-left transition hover:border-[#007aff]/40"
    >
      <div className="flex items-center gap-1.5">
        {icon}
        <span className="text-[11px] font-semibold text-neutral-500">{title}</span>
        <div className="flex-1" />
        <ChevronRight className="h-3 w-3 text-neutral-300 transition group-hover:text-neutral-500" />
      </div>
      <div className="truncate text-[20px] font-semibold leading-tight tracking-tight text-neutral-900">{value}</div>
      <div className="truncate text-[11px] text-neutral-500">{subtitle}</div>
    </button>
  );
}
