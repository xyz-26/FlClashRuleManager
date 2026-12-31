import React, { useEffect, useMemo, useState } from 'react';
import { RefreshCw, Search, Terminal, WifiOff, XCircle } from 'lucide-react';
import type { AppRule, ClashConnection, FullState } from '../types';
import { api } from '../api';
import { newId } from '../utils';
import { SmallBadge, SwitchToggle } from '../components/Badge';
import { ConfirmDialog } from '../components/ConfirmDialog';
import { AppRuleEditorModal } from './AppRulesPage';

interface Props {
  state: FullState;
  onStateChange: React.Dispatch<React.SetStateAction<FullState | null>>;
  onError: (msg: string) => void;
  onToast: (msg: string) => void;
}

const FIND_PROCESS_MODES: Array<{ value: 'off' | 'strict' | 'always'; label: string }> = [
  { value: 'off', label: '关闭' },
  { value: 'strict', label: '按需' },
  { value: 'always', label: '始终' },
];

export function ConnectionsPage({ state, onStateChange, onError, onToast }: Props) {
  const { rule, probe } = state;
  const [search, setSearch] = useState('');
  const [autoRefresh, setAutoRefresh] = useState(true);
  const [togglingProcessMode, setTogglingProcessMode] = useState(false);
  const [pendingRule, setPendingRule] = useState<AppRule | null>(null);
  const [showCloseAllConfirm, setShowCloseAllConfirm] = useState(false);

  const findProcessMode = (probe.runtimeInfo?.findProcessMode || '').toLowerCase();

  const filtered = useMemo(() => {
    const q = search.trim().toLowerCase();
    if (!q) return rule.connections;
    return rule.connections.filter((c) => {
      const dest = `${c.host || c.destinationIP}${c.destinationPort ? `:${c.destinationPort}` : ''}`;
      const chain = [...c.chains].reverse().join(' → ');
      return (
        c.process.toLowerCase().includes(q) ||
        c.processPath.toLowerCase().includes(q) ||
        dest.toLowerCase().includes(q) ||
        chain.toLowerCase().includes(q) ||
        c.rule.toLowerCase().includes(q)
      );
    });
  }, [rule.connections, search]);

  const refresh = async () => {
    try {
      const conns = await api.refreshConnections();
      onStateChange((prev) => (prev ? { ...prev, rule: { ...prev.rule, connections: conns } } : prev));
    } catch (e: any) {
      onError(e.message);
    }
  };

  useEffect(() => {
    let cancelled = false;
    const pull = () => {
      api
        .refreshConnections()
        .then((conns) => {
          if (!cancelled) {
            onStateChange((prev) => (prev ? { ...prev, rule: { ...prev.rule, connections: conns } } : prev));
          }
        })
        .catch(() => {});
    };
    pull();
    if (!autoRefresh) {
      return () => {
        cancelled = true;
      };
    }
    const timer = window.setInterval(pull, 2000);
    return () => {
      cancelled = true;
      window.clearInterval(timer);
    };
  }, [autoRefresh, onStateChange]);

  const makeDraftRule = (c: ClashConnection): AppRule => {
    const defaultTarget = rule.allTargets.includes('DIRECT') ? 'DIRECT' : rule.allTargets[0] || 'DIRECT';
    if (c.processPath && !c.process) {
      const base = c.processPath.split(/[\\/]/).pop() || c.processPath;
      return {
        id: newId(),
        displayName: base.replace(/\.exe$/i, ''),
        matchMode: 'PROCESS-PATH',
        content: c.processPath,
        target: defaultTarget,
        enabled: true,
        note: '来自实时连接',
        subConditions: [],
      };
    }
    return {
      id: newId(),
      displayName: (c.process || '未知进程').replace(/\.exe$/i, ''),
      matchMode: 'PROCESS-NAME',
      content: c.process,
      target: defaultTarget,
      enabled: true,
      note: '来自实时连接',
      subConditions: [],
    };
  };

  return (
    <div className="flex h-full min-h-0 flex-col bg-white">
      <div className="flex flex-wrap items-center gap-2.5 border-b border-black/[0.08] px-3.5 py-2.5">
        <div className="relative w-full max-w-[300px]">
          <Search className="pointer-events-none absolute left-2.5 top-[7px] h-3.5 w-3.5 text-neutral-400" />
          <input
            className="input pl-8"
            placeholder="搜索进程名、路径、域名或出口..."
            value={search}
            onChange={(e) => setSearch(e.target.value)}
          />
        </div>
        <span className="text-[11px] text-neutral-500">共 {filtered.length} 条活跃连接</span>
        <div className="flex-1" />
        <div
          className="flex items-center gap-1.5"
          title="进程查找模式（Mihomo find-process-mode）：关闭(off)不解析进程；按需(strict)仅在存在进程规则时解析；始终(always)解析全部新连接。仅对新连接生效，重启 FlClash 后恢复 FlClash 原设置。"
        >
          <span className="text-[12px] text-neutral-600">进程查找</span>
          <div className="segmented">
            {FIND_PROCESS_MODES.map((opt) => (
              <button
                key={opt.value}
                type="button"
                disabled={!rule.isControllerConnected || togglingProcessMode}
                className={findProcessMode === opt.value ? 'active' : ''}
                onClick={async () => {
                  if (findProcessMode === opt.value || togglingProcessMode) return;
                  setTogglingProcessMode(true);
                  try {
                    onStateChange(await api.setFindProcessMode(opt.value));
                  } catch (e: any) {
                    onError(e.message || '切换进程查找模式失败');
                  } finally {
                    setTogglingProcessMode(false);
                  }
                }}
              >
                {opt.label}
              </button>
            ))}
          </div>
        </div>
        <label className="flex items-center gap-1.5 text-[12px] text-neutral-700">
          <SwitchToggle checked={autoRefresh} onChange={setAutoRefresh} />
          <span>2 秒自动刷新</span>
        </label>
        <button
          type="button"
          className="btn"
          disabled={!rule.isControllerConnected || rule.connections.length === 0}
          onClick={() => setShowCloseAllConfirm(true)}
        >
          <XCircle className="h-3.5 w-3.5" />
          断开全部
        </button>
        <button type="button" className="btn" onClick={refresh}>
          <RefreshCw className="h-3.5 w-3.5" />
          刷新
        </button>
      </div>

      <div className="flex-1 overflow-y-auto">
        {!rule.isControllerConnected ? (
          <div className="flex h-full flex-col items-center justify-center gap-2 p-10 text-center">
            <WifiOff className="h-10 w-10 text-neutral-400" />
            <div className="text-[16px] font-medium text-neutral-800">未连接到 FlClash 外部控制器</div>
            <div className="text-[12px] text-neutral-500">请先在 FlClash 设置中开启 External Controller（{rule.config.controllerURL}），再点击刷新。</div>
          </div>
        ) : filtered.length === 0 ? (
          <div className="flex h-full items-center justify-center text-[13px] text-neutral-500">当前没有匹配的活跃连接</div>
        ) : (
          <div className="divide-y divide-black/[0.06]">
            {filtered.map((c) => {
              const dest = `${c.host || c.destinationIP}${c.destinationPort ? `:${c.destinationPort}` : ''}`;
              const chain = [...c.chains].reverse().join(' → ');
              return (
                <div key={c.id} className="flex items-center gap-2.5 px-4 py-2 transition hover:bg-neutral-50/70">
                  <div className="flex h-[26px] w-[26px] shrink-0 items-center justify-center rounded-md bg-neutral-500/12 text-neutral-500">
                    <Terminal className="h-3.5 w-3.5" />
                  </div>
                  <div className="min-w-0 flex-1 space-y-0.5">
                    <div className="flex items-center gap-1.5">
                      <span className="truncate text-[13px] font-medium text-neutral-900">{c.process || '未知进程'}</span>
                      {c.network && <SmallBadge text={c.network} tone="blue" />}
                      <span className="truncate font-mono text-[11px] text-neutral-500" title={dest}>{dest}</span>
                    </div>
                    <div className="flex items-center gap-2">
                      {c.processPath && (
                        <span className="max-w-[360px] truncate text-[10px] text-neutral-400" title={c.processPath}>
                          {c.processPath}
                        </span>
                      )}
                      {c.rule && (
                        <SmallBadge text={c.rulePayload ? `${c.rule}: ${c.rulePayload}` : c.rule} tone="gray" />
                      )}
                    </div>
                  </div>
                  {chain && <span className="hidden max-w-[180px] truncate text-[11px] text-neutral-500 lg:inline">{chain}</span>}
                  <button
                    type="button"
                    className="btn btn-sm"
                    disabled={!c.process && !c.processPath}
                    onClick={() => setPendingRule(makeDraftRule(c))}
                  >
                    加为规则
                  </button>
                  <button
                    type="button"
                    className="btn-ghost"
                    title="断开此连接"
                    onClick={async () => {
                      try {
                        onStateChange(await api.closeConnection(c.id));
                      } catch (e: any) {
                        onError(e.message);
                      }
                    }}
                  >
                    <XCircle className="h-3.5 w-3.5" />
                  </button>
                </div>
              );
            })}
          </div>
        )}
      </div>

      {pendingRule && (
        <AppRuleEditorModal
          rule={pendingRule}
          isNew={true}
          proxyGroups={rule.availableProxyGroups}
          nodes={rule.availableNodes}
          onSave={async (saved) => {
            try {
              onStateChange(await api.addAppRule(saved));
              setPendingRule(null);
              onToast(`已从实时连接创建规则「${saved.displayName}」，点击「应用并热更新」生效`);
            } catch (e: any) {
              onError(e.message);
            }
          }}
          onClose={() => setPendingRule(null)}
        />
      )}

      <ConfirmDialog
        open={showCloseAllConfirm}
        title="确认断开全部活跃连接？"
        description={`将立即断开 FlClash 当前的 ${rule.connections.length} 条活跃连接（可能影响正在进行的 SSH、下载或音视频通话）。`}
        confirmLabel="断开全部"
        danger
        onCancel={() => setShowCloseAllConfirm(false)}
        onConfirm={async () => {
          setShowCloseAllConfirm(false);
          try {
            onStateChange(await api.closeAllConnections());
          } catch (e: any) {
            onError(e.message);
          }
        }}
      />
    </div>
  );
}
