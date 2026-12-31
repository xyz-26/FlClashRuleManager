import React, { useEffect, useMemo, useState } from 'react';
import {
  AlertTriangle,
  AppWindow,
  Check,
  CheckCircle2,
  ChevronDown,
  ChevronRight,
  Circle,
  Cpu,
  FilePlus2,
  FolderOpen,
  FolderPlus,
  LayoutGrid,
  Loader2,
  MinusCircle,
  Pencil,
  Plus,
  PlusCircle,
  RefreshCw,
  Search,
  Terminal,
  Trash2,
  X,
} from 'lucide-react';
import type {
  AppChildProcess,
  AppMatchMode,
  AppRule,
  AppSubCondition,
  FullState,
  InstalledApp,
  RunningProcessEntry,
  SubConditionKind,
} from '../types';
import { api } from '../api';
import {
  APP_MATCH_MODES,
  classicalRuleLineForApp,
  cleanPastedPathJS,
  inferDisplayNameFromPath,
  newId,
  SUB_CONDITION_KINDS,
} from '../utils';
import { SmallBadge, SwitchToggle, TargetBadge } from '../components/Badge';
import { TargetPicker } from '../components/TargetPicker';

interface Props {
  state: FullState;
  onStateChange: (next: FullState) => void;
  onError: (msg: string) => void;
}

export function AppRulesPage({ state, onStateChange, onError }: Props) {
  const { rule } = state;
  const [search, setSearch] = useState('');
  const [targetFilter, setTargetFilter] = useState('全部');
  const [editing, setEditing] = useState<AppRule | null>(null);
  const [editingIsNew, setEditingIsNew] = useState(false);
  const [showPicker, setShowPicker] = useState(false);
  const [isRefreshingApps, setIsRefreshingApps] = useState(false);

  const refreshAppsWithLoading = async (showErrorOnFail = false) => {
    setIsRefreshingApps(true);
    try {
      onStateChange(await api.refreshApps());
    } catch (e: any) {
      if (showErrorOnFail) {
        onError(e.message || '扫描应用失败');
      }
    } finally {
      setIsRefreshingApps(false);
    }
  };

  const conflictSet = useMemo(() => new Set(rule.conflictingAppRuleIds), [rule.conflictingAppRuleIds]);
  const nodeSet = useMemo(() => new Set(rule.availableNodes), [rule.availableNodes]);

  const filterOptions = useMemo(() => ['全部', ...rule.allTargets], [rule.allTargets]);

  const filtered = useMemo(() => {
    const q = search.trim().toLowerCase();
    return rule.config.appRules.filter((r) => {
      if (targetFilter !== '全部' && r.target !== targetFilter) return false;
      if (!q) return true;
      return (
        r.displayName.toLowerCase().includes(q) ||
        r.content.toLowerCase().includes(q) ||
        r.target.toLowerCase().includes(q) ||
        r.note.toLowerCase().includes(q)
      );
    });
  }, [rule.config.appRules, search, targetFilter]);

  const handleSave = async (draft: AppRule) => {
    try {
      const next = editingIsNew ? await api.addAppRule(draft) : await api.updateAppRule(draft);
      onStateChange(next);
      setEditing(null);
    } catch (e: any) {
      onError(e.message || '保存失败');
    }
  };

  const handleBatchAdd = async (apps: InstalledApp[], target: string, mode: AppMatchMode) => {
    try {
      const rules: AppRule[] = apps.map((app) => {
        const useSingleFallback = mode === 'PROCESS-PATH-WILDCARD' && Boolean(app.isSharedDirectory);
        const effectiveMode: AppMatchMode = useSingleFallback ? 'PROCESS-PATH' : mode;
        return {
          id: newId(),
          displayName: app.name,
          appBundlePath: useSingleFallback ? undefined : app.bundlePath,
          matchMode: effectiveMode,
          content:
            effectiveMode === 'PROCESS-NAME'
              ? app.executableName || app.name
              : effectiveMode === 'PROCESS-PATH'
                ? app.executablePath || app.bundlePath
                : app.wildcardPath,
          target,
          enabled: true,
          note: '',
          subConditions: [],
        };
      });
      onStateChange(await api.addAppRulesBatch(rules));
      setShowPicker(false);
    } catch (e: any) {
      onError(e.message || '批量添加失败');
    }
  };

  const handleAddSingleQuickRule = async (draft: AppRule) => {
    try {
      onStateChange(await api.addAppRule(draft));
    } catch (e: any) {
      onError(e.message || '添加规则失败');
      throw e;
    }
  };

  return (
    <div className="flex h-full min-h-0 flex-col bg-white">
      {/* Header Bar matching AppRulesView.swift */}
      <div className="flex flex-wrap items-center gap-2.5 border-b border-black/[0.08] px-3.5 py-2.5">
        <div className="relative w-full max-w-[260px]">
          <Search className="pointer-events-none absolute left-2.5 top-[7px] h-3.5 w-3.5 text-neutral-400" />
          <input
            className="input pl-8 pr-7"
            placeholder="搜索应用名、路径或备注..."
            value={search}
            onChange={(e) => setSearch(e.target.value)}
          />
          {search && (
            <button
              type="button"
              onClick={() => setSearch('')}
              className="absolute right-2 top-[7px] text-neutral-400 hover:text-neutral-600"
            >
              <X className="h-3.5 w-3.5" />
            </button>
          )}
        </div>

        <select className="select w-[160px]" value={targetFilter} onChange={(e) => setTargetFilter(e.target.value)}>
          {filterOptions.map((opt) => (
            <option key={opt} value={opt}>
              {opt === '全部' ? '目标：全部' : opt}
            </option>
          ))}
        </select>

        <div className="flex-1" />

        <button
          type="button"
          className="btn"
          onClick={() => {
            setEditingIsNew(true);
            setEditing({
              id: newId(),
              displayName: '',
              matchMode: 'PROCESS-NAME',
              content: '',
              target: rule.allTargets.includes('DIRECT') ? 'DIRECT' : rule.allTargets[0] || 'DIRECT',
              enabled: true,
              note: '',
              subConditions: [],
            });
          }}
        >
          <Terminal className="h-3.5 w-3.5" />
          添加命令行
        </button>

        <button
          type="button"
          className="btn-primary"
          onClick={() => {
            void refreshAppsWithLoading(false);
            setShowPicker(true);
          }}
        >
          <Plus className="h-3.5 w-3.5" />
          选择应用程序
        </button>
      </div>

      {/* Inset List Rows */}
      <div className="flex-1 overflow-y-auto">
        {filtered.length === 0 ? (
          <div className="flex h-full flex-col items-center justify-center gap-2.5 p-10 text-center">
            <LayoutGrid className="h-11 w-11 text-neutral-300" />
            <div className="text-[16px] font-medium text-neutral-800">
              {rule.config.appRules.length === 0 ? '还没有应用规则' : '没有匹配的规则'}
            </div>
            <div className="text-[12px] text-neutral-500">
              {rule.config.appRules.length === 0
                ? '点击右上角「选择应用程序」批量勾选，或从「实时连接」一键添加。'
                : '尝试调整搜索词或目标筛选条件。'}
            </div>
            {rule.config.appRules.length === 0 && (
              <button
                type="button"
                className="btn-primary mt-1"
                onClick={() => {
                  void refreshAppsWithLoading(false);
                  setShowPicker(true);
                }}
              >
                选择应用程序
              </button>
            )}
          </div>
        ) : (
          <div className="divide-y divide-black/[0.06]">
            {filtered.map((item) => {
              const hasConflict = conflictSet.has(item.id);
              const isNode = nodeSet.has(item.target) && !rule.availableProxyGroups.includes(item.target);
              const modeMeta = APP_MATCH_MODES.find((m) => m.value === item.matchMode);
              return (
                <div
                  key={item.id}
                  className={`flex items-center gap-3 px-4 py-2.5 transition hover:bg-neutral-50/70 ${
                    item.enabled ? '' : 'opacity-60'
                  }`}
                >
                  <SwitchToggle
                    checked={item.enabled}
                    onChange={async () => {
                      try {
                        onStateChange(await api.toggleAppRule(item.id));
                      } catch (e: any) {
                        onError(e.message);
                      }
                    }}
                  />

                  <div className="flex h-[30px] w-[30px] shrink-0 items-center justify-center rounded-md bg-neutral-500/12 text-neutral-500">
                    <Terminal className="h-3.5 w-3.5" />
                  </div>

                  <div className="min-w-0 flex-1 space-y-0.5">
                    <div className="flex flex-wrap items-center gap-1.5">
                      <span className="text-[13px] font-medium text-neutral-900">{item.displayName || item.content}</span>
                      <SmallBadge text={modeMeta?.short || item.matchMode} tone="blue" />
                      {item.subConditions.length > 0 && (
                        <SmallBadge text={`复合 ×${item.subConditions.length}`} tone="purple" />
                      )}
                      {hasConflict && <SmallBadge text="重复冲突" tone="orange" />}
                      {item.note && <span className="truncate text-[11px] text-neutral-400">{item.note}</span>}
                    </div>
                    <div className="truncate font-mono text-[11px] text-neutral-500" title={classicalRuleLineForApp(item)}>
                      {classicalRuleLineForApp(item)}
                    </div>
                  </div>

                  <TargetBadge target={item.target} isNode={isNode} />

                  <button
                    type="button"
                    className="btn-ghost"
                    title="编辑规则"
                    onClick={() => {
                      setEditingIsNew(false);
                      setEditing(structuredClone(item));
                    }}
                  >
                    <Pencil className="h-3.5 w-3.5" />
                  </button>

                  <button
                    type="button"
                    className="btn-ghost text-red-500 hover:bg-red-50 hover:text-red-600"
                    title="删除规则"
                    onClick={async () => {
                      try {
                        onStateChange(await api.deleteAppRule(item.id));
                      } catch (e: any) {
                        onError(e.message);
                      }
                    }}
                  >
                    <Trash2 className="h-3.5 w-3.5" />
                  </button>
                </div>
              );
            })}
          </div>
        )}
      </div>

      {editing && (
        <AppRuleEditorModal
          rule={editing}
          isNew={editingIsNew}
          proxyGroups={rule.availableProxyGroups}
          nodes={rule.availableNodes}
          onSave={handleSave}
          onClose={() => setEditing(null)}
        />
      )}

      {showPicker && (
        <AppPickerModal
          apps={rule.installedApps}
          runningProcesses={rule.runningProcesses || []}
          proxyGroups={rule.availableProxyGroups}
          nodes={rule.availableNodes}
          defaultTarget={rule.allTargets.includes('DIRECT') ? 'DIRECT' : rule.allTargets[0] || 'DIRECT'}
          isRefreshingApps={isRefreshingApps}
          onRefreshApps={() => refreshAppsWithLoading(true)}
          onAdd={handleBatchAdd}
          onAddSingleRule={handleAddSingleQuickRule}
          onAddPaths={async (paths, target, mode) => {
            try {
              onStateChange(await api.addAppRulesFromPaths(paths, target, mode));
              setShowPicker(false);
            } catch (e: any) {
              onError(e.message || '按路径添加失败');
            }
          }}
          onError={onError}
          onClose={() => setShowPicker(false)}
        />
      )}
    </div>
  );
}

// MARK: - AppPickerModal (Apps + Task Manager Processes + File/Folder/.lnk Picker + Paste Path)

function AppPickerModal({
  apps,
  runningProcesses,
  proxyGroups,
  nodes,
  defaultTarget,
  isRefreshingApps,
  onRefreshApps,
  onAdd,
  onAddSingleRule,
  onAddPaths,
  onError,
  onClose,
}: {
  apps: InstalledApp[];
  runningProcesses: RunningProcessEntry[];
  proxyGroups: string[];
  nodes: string[];
  defaultTarget: string;
  isRefreshingApps: boolean;
  onRefreshApps: () => Promise<void>;
  onAdd: (apps: InstalledApp[], target: string, mode: AppMatchMode) => Promise<void>;
  onAddSingleRule: (rule: AppRule) => Promise<void>;
  onAddPaths: (paths: string[], target: string, mode?: string) => Promise<void>;
  onError: (msg: string) => void;
  onClose: () => void;
}) {
  const [mainTab, setMainTab] = useState<'apps' | 'processes'>('apps');
  const [search, setSearch] = useState('');
  const [pastedPath, setPastedPath] = useState('');
  const [appFilter, setAppFilter] = useState<'all' | 'running' | 'installed'>('all');
  const [hideNoise, setHideNoise] = useState(true);
  const [selected, setSelected] = useState<Set<string>>(new Set());
  const [expandedApps, setExpandedApps] = useState<Set<string>>(new Set());
  const [expandedProcs, setExpandedProcs] = useState<Set<string>>(new Set());
  const [addedKeys, setAddedKeys] = useState<Set<string>>(new Set());
  const [addingKeys, setAddingKeys] = useState<Set<string>>(new Set());
  const [matchMode, setMatchMode] = useState<AppMatchMode>('PROCESS-PATH-WILDCARD');
  const [target, setTarget] = useState(defaultTarget);
  const [pickingKind, setPickingKind] = useState<'file' | 'folder' | null>(null);
  const [submittingBatch, setSubmittingBatch] = useState(false);
  const [submittingPaths, setSubmittingPaths] = useState(false);

  const filteredApps = useMemo(() => {
    const q = search.trim().toLowerCase();
    return apps.filter((a) => {
      if (appFilter === 'running' && !a.isRunning) return false;
      if (appFilter === 'installed' && a.isRunning) return false;
      if (!q) return true;
      if (
        a.name.toLowerCase().includes(q) ||
        a.bundlePath.toLowerCase().includes(q) ||
        (a.executableName || '').toLowerCase().includes(q) ||
        (a.executablePath || '').toLowerCase().includes(q)
      ) {
        return true;
      }
      return (a.childProcesses || []).some(
        (c) =>
          c.name.toLowerCase().includes(q) ||
          c.executableName.toLowerCase().includes(q) ||
          c.executablePath.toLowerCase().includes(q)
      );
    });
  }, [apps, search, appFilter]);

  const filteredProcs = useMemo(() => {
    const q = search.trim().toLowerCase();
    return runningProcesses.filter((p) => {
      if (hideNoise && p.isSystemNoise) return false;
      if (!q) return true;
      if (
        p.name.toLowerCase().includes(q) ||
        p.executableName.toLowerCase().includes(q) ||
        p.executablePath.toLowerCase().includes(q) ||
        p.appRoot.toLowerCase().includes(q)
      ) {
        return true;
      }
      return (p.children || []).some(
        (c) =>
          c.name.toLowerCase().includes(q) ||
          c.executableName.toLowerCase().includes(q) ||
          c.executablePath.toLowerCase().includes(q)
      );
    });
  }, [runningProcesses, search, hideNoise]);

  const desktopProcs = useMemo(() => filteredProcs.filter((p) => p.hasWindow), [filteredProcs]);
  const backgroundProcs = useMemo(() => filteredProcs.filter((p) => !p.hasWindow), [filteredProcs]);

  const toggle = (id: string) => {
    setSelected((prev) => {
      const next = new Set(prev);
      if (next.has(id)) next.delete(id);
      else next.add(id);
      return next;
    });
  };

  const toggleExpandApp = (id: string) => {
    setExpandedApps((prev) => {
      const next = new Set(prev);
      if (next.has(id)) next.delete(id);
      else next.add(id);
      return next;
    });
  };

  const toggleExpandProc = (id: string) => {
    setExpandedProcs((prev) => {
      const next = new Set(prev);
      if (next.has(id)) next.delete(id);
      else next.add(id);
      return next;
    });
  };

  const markAdded = (key: string) => {
    setAddedKeys((prev) => {
      const next = new Set(prev);
      next.add(key);
      return next;
    });
  };

  const addOnlyThisProcess = async (exePath: string, exeName: string, displayName: string) => {
    const key = `proc:${exePath.toLowerCase()}`;
    if (addedKeys.has(key) || addingKeys.has(key)) return;
    setAddingKeys((prev) => new Set(prev).add(key));
    try {
      await onAddSingleRule({
        id: newId(),
        displayName: displayName || exeName.replace(/\.exe$/i, ''),
        matchMode: 'PROCESS-PATH',
        content: exePath,
        target,
        enabled: true,
        note: '',
        subConditions: [],
      });
      markAdded(key);
    } finally {
      setAddingKeys((prev) => {
        const next = new Set(prev);
        next.delete(key);
        return next;
      });
    }
  };

  const addDirWildcardForProc = async (p: RunningProcessEntry) => {
    const root = p.appRoot.replace(/[\\/]+$/, '');
    const sep = root.includes('\\') || /^[a-zA-Z]:/.test(root) ? '\\' : '/';
    const key = `dir:${root.toLowerCase()}`;
    if (addedKeys.has(key) || addingKeys.has(key)) return;
    setAddingKeys((prev) => new Set(prev).add(key));
    try {
      await onAddSingleRule({
        id: newId(),
        displayName: p.name || inferDisplayNameFromPath(root),
        appBundlePath: root,
        matchMode: 'PROCESS-PATH-WILDCARD',
        content: `${root}${sep}*`,
        target,
        enabled: true,
        note: '',
        subConditions: [],
      });
      markAdded(key);
    } finally {
      setAddingKeys((prev) => {
        const next = new Set(prev);
        next.delete(key);
        return next;
      });
    }
  };

  const handleNativePick = async (kind: 'file' | 'folder') => {
    setPickingKind(kind);
    try {
      const res = await api.pickPath(kind);
      if (!res.cancelled && res.paths.length > 0) {
        await onAddPaths(
          res.paths,
          target,
          kind === 'folder' ? 'PROCESS-PATH-WILDCARD' : matchMode === 'PROCESS-NAME' ? 'PROCESS-NAME' : matchMode
        );
      }
    } catch (e: any) {
      onError(e.message || '打开系统选择框失败');
    } finally {
      setPickingKind(null);
    }
  };

  const handlePasteSubmit = async () => {
    const lines = pastedPath
      .split(/\r?\n/)
      .map((l) => cleanPastedPathJS(l))
      .filter(Boolean);
    if (lines.length === 0 || submittingPaths) return;
    setSubmittingPaths(true);
    try {
      await onAddPaths(lines, target, matchMode === 'PROCESS-PATH-WILDCARD' ? 'PROCESS-PATH-WILDCARD' : '');
    } finally {
      setSubmittingPaths(false);
    }
  };

  const renderChildRow = (c: AppChildProcess, indentClass = 'pl-14') => {
    const key = `proc:${c.executablePath.toLowerCase()}`;
    const isAdded = addedKeys.has(key);
    const isAdding = addingKeys.has(key);
    return (
      <div
        key={c.executablePath}
        className={`flex items-center gap-2.5 border-t border-black/[0.04] bg-neutral-50/70 py-1.5 pr-4 ${indentClass}`}
      >
        <div className="min-w-0 flex-1">
          <div className="flex flex-wrap items-center gap-1.5">
            <span className="truncate text-[12px] font-medium text-neutral-800">{c.name || c.executableName}</span>
            <span className="font-mono text-[11px] text-neutral-500">{c.executableName}</span>
            {c.pids.length > 1 && <SmallBadge text={`×${c.pids.length}`} tone="gray" />}
            {c.parentName && <span className="text-[11px] text-neutral-400">父：{c.parentName}</span>}
          </div>
          <div className="truncate font-mono text-[10px] text-neutral-400">{c.executablePath}</div>
        </div>
        <button
          type="button"
          disabled={isAdding}
          className={`btn btn-sm shrink-0 ${isAdded ? 'border-emerald-200 bg-emerald-50 text-emerald-700' : ''}`}
          onClick={() => addOnlyThisProcess(c.executablePath, c.executableName, c.name).catch(() => {})}
        >
          {isAdding ? (
            <>
              <Loader2 className="h-3 w-3 animate-spin" /> 添加中...
            </>
          ) : isAdded ? (
            <>
              <Check className="h-3 w-3" /> 已添加
            </>
          ) : (
            '仅此进程'
          )}
        </button>
      </div>
    );
  };

  const renderProcessSection = (title: string, icon: React.ReactNode, items: RunningProcessEntry[]) => {
    if (items.length === 0) return null;
    return (
      <div>
        <div className="sticky top-0 z-10 flex items-center gap-1.5 border-b border-black/[0.06] bg-neutral-100/95 px-4 py-1.5 text-[11px] font-semibold text-neutral-600 backdrop-blur">
          {icon}
          <span>{title}</span>
          <span className="text-neutral-400">({items.length})</span>
        </div>
        <div className="divide-y divide-black/[0.05]">
          {items.map((p) => {
            const hasChildren = p.children && p.children.length > 0;
            const expanded = expandedProcs.has(p.id);
            const procKey = `proc:${p.executablePath.toLowerCase()}`;
            const procAdded = addedKeys.has(procKey);
            const procAdding = addingKeys.has(procKey);
            const dirRoot = p.appRoot.replace(/[\\/]+$/, '');
            const dirKey = `dir:${dirRoot.toLowerCase()}`;
            const dirAdded = addedKeys.has(dirKey);
            const dirAdding = addingKeys.has(dirKey);
            const totalPids = p.pids.length + (p.children || []).reduce((acc, c) => acc + c.pids.length, 0);
            return (
              <div key={p.id}>
                <div className="flex items-center gap-2 px-3 py-2 hover:bg-neutral-50">
                  <button
                    type="button"
                    disabled={!hasChildren}
                    onClick={() => hasChildren && toggleExpandProc(p.id)}
                    className={`flex h-5 w-5 shrink-0 items-center justify-center rounded ${
                      hasChildren ? 'text-neutral-500 hover:bg-black/5' : 'text-transparent'
                    }`}
                    title={hasChildren ? '展开/收起子进程' : ''}
                  >
                    {expanded ? <ChevronDown className="h-3.5 w-3.5" /> : <ChevronRight className="h-3.5 w-3.5" />}
                  </button>

                  <div className="flex h-[28px] w-[28px] shrink-0 items-center justify-center rounded-md bg-neutral-500/12 text-neutral-500">
                    {p.hasWindow ? <AppWindow className="h-3.5 w-3.5 text-[#007aff]" /> : <Cpu className="h-3.5 w-3.5" />}
                  </div>

                  <div className="min-w-0 flex-1">
                    <div className="flex flex-wrap items-center gap-1.5">
                      <span className="truncate text-[13px] font-medium text-neutral-900">{p.name}</span>
                      <span className="font-mono text-[11px] text-neutral-500">{p.executableName}</span>
                      {totalPids > 1 && <SmallBadge text={`${totalPids} 进程`} tone="green" />}
                      {hasChildren && <SmallBadge text={`${p.children.length} 子项`} tone="blue" />}
                      {p.isSharedDirectory && <SmallBadge text="公共目录" tone="orange" />}
                      {p.parentName && !hasChildren && (
                        <span className="text-[11px] text-neutral-400">父：{p.parentName}</span>
                      )}
                    </div>
                    <div className="truncate font-mono text-[11px] text-neutral-400" title={p.executablePath}>
                      {p.executablePath}
                    </div>
                  </div>

                  <div className="flex shrink-0 items-center gap-1.5">
                    {!p.isSharedDirectory && dirRoot && (
                      <button
                        type="button"
                        disabled={dirAdding}
                        className={`btn btn-sm ${dirAdded ? 'border-emerald-200 bg-emerald-50 text-emerald-700' : ''}`}
                        onClick={() => addDirWildcardForProc(p).catch(() => {})}
                      >
                        {dirAdding ? (
                          <>
                            <Loader2 className="h-3 w-3 animate-spin" /> 添加中...
                          </>
                        ) : dirAdded ? (
                          <>
                            <Check className="h-3 w-3" /> 已按目录添加
                          </>
                        ) : (
                          '按目录通配'
                        )}
                      </button>
                    )}
                    <button
                      type="button"
                      disabled={procAdding}
                      className={`btn btn-sm ${procAdded ? 'border-emerald-200 bg-emerald-50 text-emerald-700' : ''}`}
                      onClick={() => addOnlyThisProcess(p.executablePath, p.executableName, p.name).catch(() => {})}
                    >
                      {procAdding ? (
                        <>
                          <Loader2 className="h-3 w-3 animate-spin" /> 添加中...
                        </>
                      ) : procAdded ? (
                        <>
                          <Check className="h-3 w-3" /> 已添加
                        </>
                      ) : (
                        '仅此进程'
                      )}
                    </button>
                  </div>
                </div>
                {expanded && hasChildren && (
                  <div>{p.children.map((c) => renderChildRow(c, 'pl-12'))}</div>
                )}
              </div>
            );
          })}
        </div>
      </div>
    );
  };

  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/30 p-4">
      <div className="flex h-[620px] max-h-[90vh] w-full max-w-[880px] flex-col overflow-hidden rounded-xl border border-black/[0.12] bg-white shadow-2xl">
        {/* Header with 2 clean top tabs */}
        <div className="flex shrink-0 flex-wrap items-center gap-2 border-b border-black/[0.08] px-4 py-3">
          <h3 className="text-[15px] font-semibold text-neutral-900">选择应用程序</h3>
          <div className="segmented ml-1">
            <button type="button" className={mainTab === 'apps' ? 'active' : ''} onClick={() => setMainTab('apps')}>
              应用程序
            </button>
            <button
              type="button"
              className={mainTab === 'processes' ? 'active' : ''}
              onClick={() => setMainTab('processes')}
            >
              运行中进程
            </button>
          </div>
          <div className="flex-1" />
          <button type="button" className="btn" disabled={pickingKind !== null} onClick={() => handleNativePick('file')}>
            {pickingKind === 'file' ? <Loader2 className="h-3.5 w-3.5 animate-spin" /> : <FilePlus2 className="h-3.5 w-3.5" />}
            {pickingKind === 'file' ? '选择中...' : '选择文件...'}
          </button>
          <button type="button" className="btn" disabled={pickingKind !== null} onClick={() => handleNativePick('folder')}>
            {pickingKind === 'folder' ? <Loader2 className="h-3.5 w-3.5 animate-spin" /> : <FolderOpen className="h-3.5 w-3.5" />}
            {pickingKind === 'folder' ? '选择中...' : '选择目录...'}
          </button>
          <button type="button" className="btn" disabled={isRefreshingApps} onClick={() => void onRefreshApps()}>
            <RefreshCw className={`h-3.5 w-3.5 ${isRefreshingApps ? 'animate-spin' : ''}`} />
            {isRefreshingApps ? '扫描中...' : '重新扫描'}
          </button>
        </div>

        {/* Paste path bar */}
        <div className="flex shrink-0 items-center gap-2 border-b border-black/[0.06] bg-neutral-50/60 px-4 py-2">
          <input
            className="input flex-1 bg-white font-mono"
            placeholder='直接粘贴路径（支持 .exe、.lnk、目录、通配或带引号路径，如 "C:\Program Files\App\app.exe"）...'
            value={pastedPath}
            onChange={(e) => setPastedPath(e.target.value)}
            onKeyDown={(e) => {
              if (e.key === 'Enter' && pastedPath.trim()) {
                e.preventDefault();
                handlePasteSubmit();
              }
            }}
          />
          <button
            type="button"
            className="btn shrink-0"
            disabled={!cleanPastedPathJS(pastedPath) || submittingPaths}
            onClick={() => void handlePasteSubmit()}
          >
            {submittingPaths && <Loader2 className="h-3.5 w-3.5 animate-spin" />}
            {submittingPaths ? '添加中...' : '按路径添加'}
          </button>
        </div>

        {/* Filter bar */}
        <div className="flex shrink-0 flex-wrap items-center gap-2 border-b border-black/[0.08] px-4 py-2">
          <div className="relative min-w-[180px] flex-1">
            <Search className="pointer-events-none absolute left-2.5 top-[7px] h-3.5 w-3.5 text-neutral-400" />
            <input
              className="input pl-8"
              placeholder={
                mainTab === 'apps'
                  ? '搜索应用名、目录、主程序或子进程...'
                  : '搜索进程描述、exe 文件名或路径...'
              }
              value={search}
              onChange={(e) => setSearch(e.target.value)}
            />
          </div>

          {mainTab === 'apps' ? (
            <>
              <div className="segmented">
                {(['all', 'running', 'installed'] as const).map((t) => (
                  <button key={t} type="button" className={appFilter === t ? 'active' : ''} onClick={() => setAppFilter(t)}>
                    {t === 'all' ? '全部' : t === 'running' ? '运行中' : '已安装'}
                  </button>
                ))}
              </div>

              <select className="select w-[178px] shrink-0" value={matchMode} onChange={(e) => setMatchMode(e.target.value as AppMatchMode)}>
                <option value="PROCESS-PATH-WILDCARD">应用目录通配（推荐）</option>
                <option value="PROCESS-NAME">仅主进程名</option>
                <option value="PROCESS-PATH">主程序完整路径</option>
              </select>
            </>
          ) : (
            <label className="flex cursor-pointer items-center gap-1.5 rounded-md border border-black/[0.08] bg-neutral-50 px-2.5 py-1 text-[12px] text-neutral-700 select-none">
              <input
                type="checkbox"
                className="accent-[#007aff]"
                checked={hideNoise}
                onChange={(e) => setHideNoise(e.target.checked)}
              />
              <span>隐藏系统/驱动后台进程</span>
            </label>
          )}

          <TargetPicker value={target} onChange={setTarget} proxyGroups={proxyGroups} nodes={nodes} />
        </div>

        {/* Body */}
        {mainTab === 'apps' ? (
          <div className="min-h-0 flex-1 divide-y divide-black/[0.05] overflow-y-auto">
            {filteredApps.length === 0 ? (
              <div className="flex h-full items-center justify-center gap-2 text-[13px] text-neutral-400">
                {isRefreshingApps ? (
                  <>
                    <Loader2 className="h-4 w-4 animate-spin" />
                    <span>正在扫描本机应用与进程...</span>
                  </>
                ) : (
                  '未找到匹配的应用'
                )}
              </div>
            ) : (
              filteredApps.map((app) => {
                const isSelected = selected.has(app.id);
                const children = app.childProcesses || [];
                const hasChildren = children.length > 0;
                const expanded = expandedApps.has(app.id);
                const procCount = app.runningProcessCount || children.length;
                const previewText =
                  matchMode === 'PROCESS-NAME'
                    ? `进程名 · ${app.executableName || app.name}`
                    : matchMode === 'PROCESS-PATH'
                      ? `单文件 · ${app.executablePath || app.bundlePath}`
                      : app.isSharedDirectory
                        ? `单文件（公共目录保护）· ${app.executablePath || app.bundlePath}`
                        : `目录通配 · ${app.wildcardPath}`;

                return (
                  <div key={app.id}>
                    <div className="flex w-full items-center gap-2 px-3 py-2 text-left transition hover:bg-neutral-50">
                      <button
                        type="button"
                        disabled={!hasChildren}
                        onClick={() => hasChildren && toggleExpandApp(app.id)}
                        className={`flex h-5 w-5 shrink-0 items-center justify-center rounded ${
                          hasChildren ? 'text-neutral-500 hover:bg-black/5' : 'text-transparent'
                        }`}
                        title={hasChildren ? '展开/收起子进程' : ''}
                      >
                        {expanded ? <ChevronDown className="h-3.5 w-3.5" /> : <ChevronRight className="h-3.5 w-3.5" />}
                      </button>

                      <button
                        type="button"
                        onClick={() => toggle(app.id)}
                        className="flex min-w-0 flex-1 items-center gap-2.5 text-left"
                      >
                        {isSelected ? (
                          <CheckCircle2 className="h-[18px] w-[18px] shrink-0 text-[#007aff]" />
                        ) : (
                          <Circle className="h-[18px] w-[18px] shrink-0 text-neutral-300" />
                        )}
                        <div className="flex h-[28px] w-[28px] shrink-0 items-center justify-center rounded-md bg-neutral-500/12 text-neutral-500">
                          {app.hasWindow ? (
                            <AppWindow className="h-3.5 w-3.5 text-[#007aff]" />
                          ) : (
                            <Terminal className="h-3.5 w-3.5" />
                          )}
                        </div>
                        <div className="min-w-0 flex-1">
                          <div className="flex flex-wrap items-center gap-1.5">
                            <span className="truncate text-[13px] font-medium text-neutral-900">{app.name}</span>
                            {app.isRunning && (
                              <SmallBadge text={`运行中 · ${procCount} 进程`} tone="green" />
                            )}
                            {app.isSharedDirectory && <SmallBadge text="公共目录" tone="orange" />}
                            {app.source === 'shortcut' && <SmallBadge text="快捷方式" tone="blue" />}
                          </div>
                          <div className="truncate font-mono text-[11px] text-neutral-400" title={previewText}>
                            {previewText}
                          </div>
                        </div>
                      </button>
                    </div>
                    {expanded && hasChildren && (
                      <div>{children.map((c) => renderChildRow(c, 'pl-[68px]'))}</div>
                    )}
                  </div>
                );
              })
            )}
          </div>
        ) : (
          <div className="min-h-0 flex-1 overflow-y-auto">
            {desktopProcs.length === 0 && backgroundProcs.length === 0 ? (
              <div className="flex h-full items-center justify-center gap-2 text-[13px] text-neutral-400">
                {isRefreshingApps ? (
                  <>
                    <Loader2 className="h-4 w-4 animate-spin" />
                    <span>正在扫描本机应用与进程...</span>
                  </>
                ) : (
                  '未找到匹配的运行中进程'
                )}
              </div>
            ) : (
              <>
                {renderProcessSection('桌面应用（有窗口）', <AppWindow className="h-3.5 w-3.5 text-[#007aff]" />, desktopProcs)}
                {renderProcessSection('后台进程', <Cpu className="h-3.5 w-3.5 text-neutral-500" />, backgroundProcs)}
              </>
            )}
          </div>
        )}

        {/* Footer */}
        <div className="flex shrink-0 items-center gap-2 border-t border-black/[0.08] bg-neutral-50/70 px-4 py-3">
          {mainTab === 'apps' ? (
            <>
              <span className="text-[12px] text-neutral-500">
                已选择 {selected.size} 个应用{addedKeys.size > 0 ? ` · 已快捷添加 ${addedKeys.size} 条` : ''}
              </span>
              <div className="flex-1" />
              <button type="button" className="btn" disabled={submittingBatch} onClick={onClose}>取消</button>
              <button
                type="button"
                className="btn-primary"
                disabled={selected.size === 0 || submittingBatch}
                onClick={async () => {
                  setSubmittingBatch(true);
                  try {
                    await onAdd(apps.filter((a) => selected.has(a.id)), target, matchMode);
                  } finally {
                    setSubmittingBatch(false);
                  }
                }}
              >
                {submittingBatch && <Loader2 className="h-3.5 w-3.5 animate-spin" />}
                {submittingBatch ? '添加中...' : '添加到规则'}
              </button>
            </>
          ) : (
            <>
              <span className="text-[12px] text-neutral-500">
                桌面应用 {desktopProcs.length} · 后台进程 {backgroundProcs.length}
                {addedKeys.size > 0 ? ` · 已添加 ${addedKeys.size} 条` : ''}
              </span>
              <div className="flex-1" />
              <button type="button" className="btn-primary" onClick={onClose}>完成</button>
            </>
          )}
        </div>
      </div>
    </div>
  );
}

// MARK: - AppRuleEditorModal (Exported for ConnectionsPage reuse)

export function AppRuleEditorModal({
  rule: initial,
  isNew = false,
  proxyGroups,
  nodes,
  onSave,
  onClose,
}: {
  rule: AppRule;
  isNew?: boolean;
  proxyGroups: string[];
  nodes: string[];
  onSave: (r: AppRule) => Promise<void> | void;
  onClose: () => void;
}) {
  const [draft, setDraft] = useState<AppRule>(initial);
  const [errors, setErrors] = useState<string[]>([]);
  const [picking, setPicking] = useState(false);
  const [saving, setSaving] = useState(false);

  useEffect(() => {
    let active = true;
    const timer = window.setTimeout(() => {
      const cleaned = cleanPastedPathJS(draft.content);
      if (!cleaned) {
        if (active) setErrors(['匹配值不能为空']);
        return;
      }
      api
        .validateRule('app', { ...draft, content: cleaned })
        .then((res) => {
          if (active) setErrors(res.errors || []);
        })
        .catch(() => {});
    }, 150);
    return () => {
      active = false;
      window.clearTimeout(timer);
    };
  }, [draft]);

  const pickIntoField = async (kind: 'file' | 'folder') => {
    setPicking(true);
    try {
      const res = await api.pickPath(kind);
      if (res.cancelled || res.paths.length === 0) return;
      const chosen = cleanPastedPathJS(res.paths[0]);
      if (kind === 'folder') {
        const sep = chosen.includes('\\') || /^[a-zA-Z]:/.test(chosen) ? '\\' : '/';
        const trimmed = chosen.replace(/[\\/]+$/, '');
        setDraft((prev) => ({
          ...prev,
          matchMode: 'PROCESS-PATH-WILDCARD',
          content: `${trimmed}${sep}*`,
          appBundlePath: trimmed,
          displayName: prev.displayName.trim() ? prev.displayName : inferDisplayNameFromPath(trimmed),
        }));
      } else {
        setDraft((prev) => ({
          ...prev,
          matchMode: prev.matchMode === 'PROCESS-NAME' ? 'PROCESS-NAME' : 'PROCESS-PATH',
          content: prev.matchMode === 'PROCESS-NAME' ? chosen.split(/[\\/]/).pop() || chosen : chosen,
          displayName: prev.displayName.trim() ? prev.displayName : inferDisplayNameFromPath(chosen),
        }));
      }
    } catch {
      // handled silently in inline editor
    } finally {
      setPicking(false);
    }
  };

  const addSub = () => {
    setDraft((prev) => ({
      ...prev,
      subConditions: [
        ...prev.subConditions,
        { id: newId(), kind: 'DOMAIN-SUFFIX', value: '', negated: false, noResolve: true },
      ],
    }));
  };

  const updateSub = (id: string, patch: Partial<AppSubCondition>) => {
    setDraft((prev) => ({
      ...prev,
      subConditions: prev.subConditions.map((s) => (s.id === id ? { ...s, ...patch } : s)),
    }));
  };

  const removeSub = (id: string) => {
    setDraft((prev) => ({
      ...prev,
      subConditions: prev.subConditions.filter((s) => s.id !== id),
    }));
  };

  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/30 p-4">
      <div className="flex max-h-[90vh] w-full max-w-[640px] flex-col overflow-hidden rounded-xl border border-black/[0.12] bg-[#f5f5f7] shadow-2xl">
        <div className="flex shrink-0 items-center gap-2.5 border-b border-black/[0.08] bg-white px-4 py-3">
          <div className="flex h-[28px] w-[28px] items-center justify-center rounded-md bg-neutral-500/12 text-neutral-500">
            <Terminal className="h-3.5 w-3.5" />
          </div>
          <h3 className="text-[15px] font-semibold text-neutral-900">{isNew ? '新建应用规则' : '编辑应用规则'}</h3>
          <div className="flex-1" />
          <button type="button" className="btn-ghost" onClick={onClose}>
            <X className="h-4 w-4" />
          </button>
        </div>

        <div className="min-h-0 flex-1 space-y-3 overflow-y-auto p-4">
          {/* 基础信息 */}
          <div className="space-y-1">
            <div className="px-1 text-[11px] font-semibold text-neutral-500">基础信息</div>
            <div className="card space-y-2.5 p-3.5">
              <div className="grid grid-cols-[90px_1fr] items-center gap-2">
                <span className="text-[12px] text-neutral-600">显示名称</span>
                <div className="min-w-0">
                  <input
                    className="input"
                    placeholder="例如：Chrome 或 curl"
                    value={draft.displayName}
                    onChange={(e) => setDraft({ ...draft, displayName: e.target.value })}
                  />
                </div>
              </div>

              <div className="grid grid-cols-[90px_1fr] items-center gap-2">
                <span className="text-[12px] text-neutral-600">匹配方式</span>
                <div className="min-w-0">
                  <select
                    className="select w-full"
                    value={draft.matchMode}
                    onChange={(e) => setDraft({ ...draft, matchMode: e.target.value as AppMatchMode })}
                  >
                    {APP_MATCH_MODES.map((m) => (
                      <option key={m.value} value={m.value}>{m.label}</option>
                    ))}
                  </select>
                </div>
              </div>

              <div className="grid grid-cols-[90px_1fr] items-start gap-2">
                <span className="pt-1.5 text-[12px] text-neutral-600">匹配值</span>
                <div className="min-w-0 space-y-1.5">
                  <input
                    className="input font-mono"
                    placeholder='C:\Program Files\App\* 或 进程名（支持直接粘贴带引号路径）'
                    value={draft.content}
                    onChange={(e) => setDraft({ ...draft, content: e.target.value })}
                    onBlur={(e) => {
                      const cleaned = cleanPastedPathJS(e.target.value);
                      if (cleaned !== draft.content) {
                        setDraft((prev) => ({
                          ...prev,
                          content: cleaned,
                          displayName: prev.displayName.trim() ? prev.displayName : inferDisplayNameFromPath(cleaned),
                        }));
                      }
                    }}
                  />
                  <div className="flex flex-wrap items-center gap-2">
                    <button type="button" className="btn btn-sm" disabled={picking} onClick={() => pickIntoField('file')}>
                      <FilePlus2 className="h-3 w-3" /> 选文件...
                    </button>
                    <button type="button" className="btn btn-sm" disabled={picking} onClick={() => pickIntoField('folder')}>
                      <FolderPlus className="h-3 w-3" /> 选目录...
                    </button>
                    <span className="text-[11px] text-neutral-400">也可直接粘贴资源管理器复制的路径</span>
                  </div>
                </div>
              </div>

              <div className="grid grid-cols-[90px_1fr] items-center gap-2">
                <span className="text-[12px] text-neutral-600">目标策略</span>
                <div className="min-w-0">
                  <TargetPicker value={draft.target} onChange={(target) => setDraft({ ...draft, target })} proxyGroups={proxyGroups} nodes={nodes} />
                </div>
              </div>

              <div className="grid grid-cols-[90px_1fr] items-center gap-2">
                <span className="text-[12px] text-neutral-600">备注（可选）</span>
                <div className="min-w-0">
                  <input className="input" value={draft.note} onChange={(e) => setDraft({ ...draft, note: e.target.value })} />
                </div>
              </div>

              <div className="flex items-center justify-between pt-0.5">
                <span className="text-[12px] text-neutral-700">启用此规则</span>
                <SwitchToggle checked={draft.enabled} onChange={(enabled) => setDraft({ ...draft, enabled })} />
              </div>
            </div>
          </div>

          {/* 细分条件 */}
          <div className="space-y-1">
            <div className="px-1 text-[11px] font-semibold text-neutral-500">单应用细分条件（可选）</div>
            <div className="card space-y-2 p-3.5">
              {draft.subConditions.length === 0 ? (
                <div className="text-[12px] text-neutral-400">未添加附加条件（匹配该应用的全部流量）</div>
              ) : (
                draft.subConditions.map((sc) => {
                  const meta = SUB_CONDITION_KINDS.find((k) => k.value === sc.kind);
                  return (
                    <div key={sc.id} className="flex flex-wrap items-center gap-2">
                      <select
                        className="select w-[68px]"
                        value={sc.negated ? 'exclude' : 'match'}
                        onChange={(e) => updateSub(sc.id, { negated: e.target.value === 'exclude' })}
                      >
                        <option value="match">符合</option>
                        <option value="exclude">排除</option>
                      </select>
                      <select
                        className="select w-[112px]"
                        value={sc.kind}
                        onChange={(e) => updateSub(sc.id, { kind: e.target.value as SubConditionKind })}
                      >
                        {SUB_CONDITION_KINDS.map((k) => (
                          <option key={k.value} value={k.value}>{k.label}</option>
                        ))}
                      </select>
                      <input
                        className="input flex-1 min-w-[140px] font-mono"
                        placeholder={meta?.placeholder}
                        value={sc.value}
                        onChange={(e) => updateSub(sc.id, { value: e.target.value })}
                      />
                      {meta?.noResolve && (
                        <label className="flex items-center gap-1 text-[11px] text-neutral-600">
                          <SwitchToggle checked={sc.noResolve} onChange={(noResolve) => updateSub(sc.id, { noResolve })} />
                          <span>no-resolve</span>
                        </label>
                      )}
                      <button type="button" className="text-red-500 hover:text-red-600" onClick={() => removeSub(sc.id)}>
                        <MinusCircle className="h-4 w-4" />
                      </button>
                    </div>
                  );
                })
              )}
              <button type="button" className="inline-flex items-center gap-1.5 text-[12px] font-medium text-[#007aff] hover:underline" onClick={addSub}>
                <PlusCircle className="h-3.5 w-3.5" />
                叠加细分条件（AND / NOT）
              </button>
            </div>
          </div>

          {/* 预览 */}
          <div className="space-y-1">
            <div className="px-1 text-[11px] font-semibold text-neutral-500">生成规则预览（classical 格式）</div>
            <div className="card space-y-1.5 p-3.5">
              <div className="select-text break-all font-mono text-[12px] text-[#007aff]">
                {classicalRuleLineForApp({ ...draft, content: cleanPastedPathJS(draft.content) }) || '—'}
              </div>
              {errors.map((err) => (
                <div key={err} className="flex items-center gap-1.5 text-[11px] text-red-600">
                  <AlertTriangle className="h-3.5 w-3.5 shrink-0" />
                  <span>{err}</span>
                </div>
              ))}
            </div>
          </div>
        </div>

        <div className="flex shrink-0 justify-end gap-2 border-t border-black/[0.08] bg-white px-4 py-2.5">
          <button type="button" className="btn" disabled={saving} onClick={onClose}>取消</button>
          <button
            type="button"
            className="btn-primary"
            disabled={errors.length > 0 || !cleanPastedPathJS(draft.content) || saving}
            onClick={async () => {
              const cleaned = cleanPastedPathJS(draft.content);
              setSaving(true);
              try {
                await onSave({
                  ...draft,
                  content: cleaned,
                  displayName: draft.displayName.trim() || inferDisplayNameFromPath(cleaned) || cleaned,
                });
              } finally {
                setSaving(false);
              }
            }}
          >
            {saving && <Loader2 className="h-3.5 w-3.5 animate-spin" />}
            {saving ? '保存中...' : '保存'}
          </button>
        </div>
      </div>
    </div>
  );
}
