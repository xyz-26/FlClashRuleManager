import React, { useCallback, useEffect, useRef, useState } from 'react';
import {
  Activity,
  AlertTriangle,
  CheckCircle2,
  GitBranch,
  Home,
  LayoutGrid,
  ListChecks,
  Loader2,
  Puzzle,
  Radio,
  RefreshCw,
  Settings,
  Sparkles,
  WifiOff,
  X,
  Zap,
} from 'lucide-react';
import type { FullState, TabKey } from './types';
import { api } from './api';
import { OverviewPage } from './pages/OverviewPage';
import { AppRulesPage } from './pages/AppRulesPage';
import { GeneralRulesPage } from './pages/GeneralRulesPage';
import { ConnectionsPage } from './pages/ConnectionsPage';
import { NodeProbePage } from './pages/NodeProbePage';
import { SettingsPage } from './pages/SettingsPage';
import { ConfirmDialog } from './components/ConfirmDialog';

const NAV_ITEMS: Array<{ key: TabKey; label: string; icon: React.ComponentType<{ className?: string }> }> = [
  { key: 'overview', label: '概览', icon: Home },
  { key: 'appRules', label: '应用规则', icon: LayoutGrid },
  { key: 'generalRules', label: '通用规则', icon: ListChecks },
  { key: 'connections', label: '实时连接', icon: Radio },
  { key: 'nodeProbe', label: '节点检测', icon: Activity },
  { key: 'settings', label: '接入与设置', icon: Settings },
];

function friendlyFetchError(e: any): string {
  const raw = String(e?.message || '');
  if (e instanceof TypeError || /failed to fetch|networkerror|load failed/i.test(raw)) {
    return '无法连接到本地后台服务（FlClashRuleManager.exe 可能已关闭或正在更新，请重新双击启动后刷新页面）';
  }
  return raw || '无法连接到本地后端服务';
}

export default function App() {
  const [state, setState] = useState<FullState | null>(null);
  const [tab, setTab] = useState<TabKey>('overview');
  const [selectedProbeScope, setSelectedProbeScope] = useState<string>('__current__');
  const [toast, setToast] = useState<{ msg: string; isError: boolean } | null>(null);
  const [showBindConfirm, setShowBindConfirm] = useState(false);

  const wasBusyRef = useRef(false);
  const lastFocusRefreshRef = useRef(0);

  const showError = useCallback((msg: string) => {
    setToast({ msg, isError: true });
  }, []);

  const showInfo = useCallback((msg: string) => {
    setToast({ msg, isError: false });
  }, []);

  const isStateBusy = useCallback(
    (s: FullState | null) =>
      Boolean(
        s &&
          (s.rule.isApplying ||
            s.rule.isBinding ||
            s.rule.isRefreshingController ||
            s.probe.isRunningDrift ||
            s.probe.isRunningAI ||
            s.probe.isRunningBucketBatch ||
            s.probe.isDownloadingEngine)
      ),
    []
  );

  const fetchState = useCallback(async () => {
    try {
      setState(await api.getState());
    } catch (e: any) {
      showError(friendlyFetchError(e));
    }
  }, [showError]);

  useEffect(() => {
    let cancelled = false;
    (async () => {
      try {
        const initial = await api.getState();
        if (cancelled) return;
        setState(initial);
        if (!initial.rule.isControllerConnected || initial.rule.mountedProviders.length === 0) {
          const refreshed = await api.refreshController(false);
          if (!cancelled) setState(refreshed);
        }
      } catch (e: any) {
        if (!cancelled) showError(friendlyFetchError(e));
      }
    })();
    return () => {
      cancelled = true;
    };
  }, [showError]);

  useEffect(() => {
    const busy = isStateBusy(state);
    if (wasBusyRef.current && !busy) {
      wasBusyRef.current = false;
      setToast(null);
      fetchState();
      return;
    }
    wasBusyRef.current = busy;
    if (!busy) return;
    const timer = window.setInterval(() => {
      fetchState();
    }, 500);
    return () => window.clearInterval(timer);
  }, [state, isStateBusy, fetchState]);

  useEffect(() => {
    const refreshOnReturn = () => {
      if (document.visibilityState === 'hidden') return;
      if (isStateBusy(state)) return;
      const now = Date.now();
      if (now - lastFocusRefreshRef.current < 2000) return;
      lastFocusRefreshRef.current = now;
      api
        .refreshController(false)
        .then((next) => setState(next))
        .catch(() => {});
    };
    window.addEventListener('focus', refreshOnReturn);
    document.addEventListener('visibilitychange', refreshOnReturn);
    return () => {
      window.removeEventListener('focus', refreshOnReturn);
      document.removeEventListener('visibilitychange', refreshOnReturn);
    };
  }, [state, isStateBusy]);

  const handleApply = useCallback(async () => {
    try {
      setToast(null);
      setState(await api.apply());
    } catch (e: any) {
      showError(friendlyFetchError(e));
    }
  }, [showError]);

  const handleRefresh = useCallback(async () => {
    try {
      setToast(null);
      setState(await api.refreshController(true));
    } catch (e: any) {
      showError(friendlyFetchError(e));
    }
  }, [showError]);

  const handleUndo = useCallback(async () => {
    try {
      setToast(null);
      setState(await api.undoDelete());
    } catch (e: any) {
      showError(friendlyFetchError(e));
    }
  }, [showError]);

  useEffect(() => {
    const onKeyDown = (e: KeyboardEvent) => {
      if (!(e.ctrlKey || e.metaKey)) return;
      const target = e.target as HTMLElement | null;
      const inInput = target && ['INPUT', 'TEXTAREA', 'SELECT'].includes(target.tagName);
      if (e.key.toLowerCase() === 's') {
        e.preventDefault();
        handleApply();
      } else if (e.key.toLowerCase() === 'r' && !inInput) {
        e.preventDefault();
        handleRefresh();
      } else if (e.key.toLowerCase() === 'z' && !inInput && state?.rule.canUndoDelete) {
        e.preventDefault();
        handleUndo();
      }
    };
    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [handleApply, handleRefresh, handleUndo, state?.rule.canUndoDelete]);

  if (!state) {
    return (
      <div className="flex h-full flex-col items-center justify-center gap-2 bg-[#f5f5f7] text-[13px] text-neutral-500">
        <div>正在加载 FlClashRuleManager...</div>
        {toast && <div className="max-w-md rounded-md bg-red-50 px-3 py-1.5 text-[12px] text-red-700">{toast.msg}</div>}
      </div>
    );
  }

  const { rule } = state;
  const needsSetup = !rule.isControllerConnected || rule.mountedProviders.length === 0;
  const isOverflow = rule.mountedSlotCount > 0 && rule.overflowSingleNodeTargets.length > 0;
  const activeTitle = NAV_ITEMS.find((n) => n.key === tab)?.label || '';

  const statusPillText = rule.isControllerConnected
    ? rule.mountedProviders.length === 0
      ? '已连接（未挂载脚本）'
      : `已连接 · ${rule.mountedProviders.length} 个规则集`
    : '未连接控制器';

  const pillDotClass = rule.isControllerConnected && rule.mountedProviders.length > 0 ? 'bg-emerald-500' : 'bg-orange-500';

  const bannerMsg = toast ? toast.msg : rule.statusMessage;
  const bannerIsError = toast ? toast.isError : rule.statusIsError;

  return (
    <div className="flex h-full overflow-hidden bg-[#f5f5f7]">
      {/* macOS-style Sidebar */}
      <aside className="flex w-[196px] shrink-0 flex-col border-r border-black/[0.08] bg-[#ececef]/85">
        <nav className="flex-1 space-y-0.5 p-2 pt-3">
          {NAV_ITEMS.map(({ key, label, icon: Icon }) => {
            const active = tab === key;
            return (
              <button
                key={key}
                type="button"
                onClick={() => setTab(key)}
                className={`flex w-full items-center justify-between rounded-md px-2.5 py-[6px] text-[13px] transition ${
                  active
                    ? 'bg-black/[0.09] font-medium text-neutral-900'
                    : 'font-normal text-neutral-700 hover:bg-black/[0.04]'
                }`}
              >
                <span className="flex items-center gap-2">
                  <Icon className={`h-[15px] w-[15px] ${active ? 'text-[#007aff]' : 'text-neutral-500'}`} />
                  <span>{label}</span>
                </span>
                {key === 'appRules' && rule.config.appRules.length > 0 && (
                  <span className="text-[11px] text-neutral-400">{rule.config.appRules.length}</span>
                )}
                {key === 'generalRules' && rule.config.generalRules.length > 0 && (
                  <span className="text-[11px] text-neutral-400">{rule.config.generalRules.length}</span>
                )}
                {key === 'settings' && needsSetup && <span className="h-[7px] w-[7px] rounded-full bg-orange-500" />}
              </button>
            );
          })}
        </nav>

        <div className="px-3.5 py-2.5 text-[10px] text-neutral-400">
          FlClashRuleManager {state.version}
        </div>
      </aside>

      {/* Main Content */}
      <main className="flex min-w-0 flex-1 flex-col overflow-hidden">
        {/* Native-style Toolbar */}
        <header className="flex h-[48px] shrink-0 items-center justify-between border-b border-black/[0.08] bg-[#f8f8fa] px-4">
          <h1 className="text-[15px] font-semibold tracking-tight text-neutral-900">{activeTitle}</h1>

          <div className="flex items-center gap-2">
            <button
              type="button"
              onClick={() => setTab('settings')}
              title="点击打开「接入与设置」"
              className="inline-flex items-center gap-1.5 rounded-full border border-black/[0.08] bg-white px-2.5 py-1 text-[11px] text-neutral-600 shadow-[0_1px_1px_rgba(0,0,0,0.02)] transition hover:bg-neutral-50"
            >
              <span className={`h-2 w-2 rounded-full ${pillDotClass}`} />
              <span>{statusPillText}</span>
            </button>

            <button
              type="button"
              className="btn"
              disabled={rule.isRefreshingController}
              onClick={handleRefresh}
              title="刷新 FlClash 连接状态、策略组与已挂载规则集 (Ctrl+R)"
            >
              <RefreshCw className={`h-3.5 w-3.5 ${rule.isRefreshingController ? 'animate-spin' : ''}`} />
              <span>刷新状态</span>
            </button>

            <button
              type="button"
              className={
                rule.hasUnsavedChanges || rule.isApplying
                  ? 'btn-primary'
                  : 'inline-flex items-center justify-center gap-1.5 rounded-md border border-black/[0.10] bg-neutral-100 px-3 py-1 text-[12px] font-medium text-neutral-500 transition hover:bg-neutral-200/75 hover:text-neutral-700 active:bg-neutral-200 disabled:cursor-not-allowed disabled:opacity-45'
              }
              disabled={rule.isApplying}
              onClick={handleApply}
              title={
                rule.hasUnsavedChanges
                  ? '存在未应用的改动，点击写入本地规则集并热更新 FlClash (Ctrl+S)'
                  : '当前无未应用改动，点击可重新写入并热更新 FlClash (Ctrl+S)'
              }
            >
              {rule.isApplying ? (
                <Loader2 className="h-3.5 w-3.5 animate-spin" />
              ) : (
                <Zap className={`h-3.5 w-3.5 ${rule.hasUnsavedChanges ? 'fill-current' : ''}`} />
              )}
              <span>{rule.isApplying ? '应用中...' : '应用并热更新'}</span>
            </button>
          </div>
        </header>

        {/* Banners matching MainView.swift */}
        {needsSetup && tab !== 'settings' && (
          <div className="flex flex-wrap items-center gap-3 border-b border-black/[0.08] bg-orange-500/[0.11] px-4 py-2.5">
            {rule.isControllerConnected ? (
              <Puzzle className="h-5 w-5 shrink-0 text-orange-600" />
            ) : (
              <WifiOff className="h-5 w-5 shrink-0 text-orange-600" />
            )}
            <div className="min-w-0 flex-1">
              <div className="text-[12px] font-semibold text-neutral-900">
                {rule.isControllerConnected ? '已连接 FlClash，但尚未挂载规则集脚本' : '尚未连接到 FlClash 外部控制器（9090）'}
              </div>
              <div className="truncate text-[11px] text-neutral-600">
                {rule.isControllerConnected
                  ? '点击「一键自动接入」挂载桥接脚本，之后改规则零重启秒生效。'
                  : '点击「一键自动接入」自动启用 9090 与密钥、绑定脚本并连接（只需一次）。'}
              </div>
            </div>
            <button
              type="button"
              className="btn-primary btn-sm"
              disabled={rule.isBinding || rule.isApplying}
              onClick={() => setShowBindConfirm(true)}
            >
              <Sparkles className="h-3 w-3" />
              {rule.isBinding ? '正在接入...' : '一键自动接入 FlClash'}
            </button>
            <button type="button" className="btn btn-sm" disabled={rule.isRefreshingController} onClick={handleRefresh}>
              重试连接
            </button>
            <button type="button" className="btn btn-sm" onClick={() => setTab('settings')}>
              详细设置
            </button>
          </div>
        )}

        {!needsSetup && rule.unmountedRuleTargets.length > 0 && (
          <div className="flex flex-wrap items-center gap-3 border-b border-black/[0.08] bg-teal-500/[0.11] px-4 py-2">
            <GitBranch className="h-5 w-5 shrink-0 text-teal-600" />
            <div className="min-w-0 flex-1">
              <div className="text-[12px] font-semibold text-neutral-900">
                {isOverflow
                  ? `独立单节点规则数量已达上限（${rule.mountedSlotCount} 个）`
                  : '升级一次配置脚本，之后切换单节点无需重启 FlClash'}
              </div>
              <div className="truncate text-[11px] text-neutral-600">
                {isOverflow
                  ? `超出上限的节点：${rule.overflowSingleNodeTargets.slice(0, 3).join('、')}`
                  : `待生效节点：${rule.unmountedRuleTargets.slice(0, 3).join('、')}`}
              </div>
            </div>
            <button
              type="button"
              className="btn-primary btn-sm"
              disabled={rule.isBinding || rule.isApplying}
              onClick={() => setShowBindConfirm(true)}
            >
              <Sparkles className="h-3 w-3" />
              {rule.isBinding ? '正在更新...' : isOverflow ? '扩容并更新' : '立即升级'}
            </button>
          </div>
        )}

        {bannerMsg && (
          <div
            className={`flex items-center gap-2 border-b border-black/[0.08] px-4 py-2 text-[12px] ${
              bannerIsError ? 'bg-red-500/[0.10] text-red-800' : 'bg-emerald-500/[0.10] text-emerald-900'
            }`}
          >
            {bannerIsError ? (
              <AlertTriangle className="h-4 w-4 shrink-0 text-red-600" />
            ) : (
              <CheckCircle2 className="h-4 w-4 shrink-0 text-emerald-600" />
            )}
            <span className="min-w-0 flex-1 truncate">{bannerMsg}</span>
            {rule.canUndoDelete && !toast && (
              <button type="button" className="btn btn-sm" onClick={handleUndo}>
                撤销
              </button>
            )}
            <button
              type="button"
              className="rounded p-0.5 text-neutral-500 hover:bg-black/5"
              onClick={async () => {
                if (toast) {
                  setToast(null);
                } else {
                  try {
                    setState(await api.clearStatus('rule'));
                  } catch {
                    setState((prev) => (prev ? { ...prev, rule: { ...prev.rule, statusMessage: '' } } : prev));
                  }
                }
              }}
            >
              <X className="h-3.5 w-3.5" />
            </button>
          </div>
        )}

        {/* Active View */}
        <div className={`flex-1 ${tab === 'overview' || tab === 'nodeProbe' || tab === 'settings' ? 'overflow-y-auto p-4' : 'flex min-h-0 flex-col overflow-hidden'}`}>
          {tab === 'overview' && (
            <OverviewPage
              state={state}
              onStateChange={setState}
              onNavigate={setTab}
              onNavigateProbeGroup={(groupName) => {
                setSelectedProbeScope(groupName);
                setTab('nodeProbe');
              }}
              onRequestAutoBind={() => setShowBindConfirm(true)}
              onApply={handleApply}
              onQuickDrift={async () => {
                try {
                  setState(await api.probeDrift());
                } catch (e: any) {
                  showError(friendlyFetchError(e));
                }
              }}
            />
          )}
          {tab === 'appRules' && <AppRulesPage state={state} onStateChange={setState} onError={showError} />}
          {tab === 'generalRules' && <GeneralRulesPage state={state} onStateChange={setState} onError={showError} />}
          {tab === 'connections' && <ConnectionsPage state={state} onStateChange={setState} onError={showError} onToast={showInfo} />}
          {tab === 'nodeProbe' && (
            <NodeProbePage
              state={state}
              scope={selectedProbeScope}
              onScopeChange={setSelectedProbeScope}
              onStateChange={setState}
              onError={showError}
              onRequestAutoBind={() => setShowBindConfirm(true)}
            />
          )}
          {tab === 'settings' && <SettingsPage state={state} onStateChange={setState} onError={showError} onToast={showInfo} />}
        </div>
      </main>

      <ConfirmDialog
        open={showBindConfirm}
        title={isOverflow ? '确认更新 FlClash 桥接脚本？' : '确认自动接入 FlClash？'}
        description="将自动备份 FlClash 的 database.sqlite 与 shared_preferences.json，必要时开启 127.0.0.1:9090 并生成随机密钥（已有配置原样保留），绑定桥接脚本后重新打开 FlClash。"
        confirmLabel="继续"
        onCancel={() => setShowBindConfirm(false)}
        onConfirm={async () => {
          setShowBindConfirm(false);
          try {
            const next = isOverflow ? await api.expandSlotsAndRebind() : await api.autoBind();
            setState(next);
          } catch (e: any) {
            showError(friendlyFetchError(e));
          }
        }}
      />
    </div>
  );
}
