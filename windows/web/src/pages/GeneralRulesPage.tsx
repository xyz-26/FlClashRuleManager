import React, { useEffect, useMemo, useState } from 'react';
import {
  AlertTriangle,
  GitBranch,
  Hand,
  ListChecks,
  Loader2,
  Network,
  Pencil,
  Plus,
  Search,
  Trash2,
  Wifi,
  X,
} from 'lucide-react';
import type { FullState, GeneralRule, GeneralRuleAction } from '../types';
import { api } from '../api';
import { classicalRuleLineForGeneral, GENERAL_ACTIONS, GENERAL_CATEGORIES, newId } from '../utils';
import { SmallBadge, SwitchToggle, TargetBadge } from '../components/Badge';
import { TargetPicker } from '../components/TargetPicker';

interface Props {
  state: FullState;
  onStateChange: (next: FullState) => void;
  onError: (msg: string) => void;
}

export function GeneralRulesPage({ state, onStateChange, onError }: Props) {
  const { rule } = state;
  const [search, setSearch] = useState('');
  const [editing, setEditing] = useState<GeneralRule | null>(null);
  const [editingIsNew, setEditingIsNew] = useState(false);
  const [applyingPreset, setApplyingPreset] = useState<'tailscale' | 'easytier' | 'lan' | 'quic' | null>(null);

  const nodeSet = useMemo(() => new Set(rule.availableNodes), [rule.availableNodes]);

  const rulesInCategory = (catKey: 'domain' | 'ip' | 'portAndLogic') => {
    const q = search.trim().toLowerCase();
    return rule.config.generalRules.filter((r) => {
      const meta = GENERAL_ACTIONS.find((a) => a.value === r.action);
      if (meta?.category !== catKey) return false;
      if (!q) return true;
      return (
        r.content.toLowerCase().includes(q) ||
        r.action.toLowerCase().includes(q) ||
        r.target.toLowerCase().includes(q) ||
        r.note.toLowerCase().includes(q)
      );
    });
  };

  const hasAny = GENERAL_CATEGORIES.some((c) => rulesInCategory(c.key).length > 0);

  const handlePreset = async (name: 'tailscale' | 'easytier' | 'lan' | 'quic') => {
    setApplyingPreset(name);
    try {
      onStateChange(await api.applyPreset(name));
    } catch (e: any) {
      onError(e.message);
    } finally {
      setApplyingPreset(null);
    }
  };

  const handleSave = async (draft: GeneralRule) => {
    try {
      const next = editingIsNew ? await api.addGeneralRule(draft) : await api.updateGeneralRule(draft);
      onStateChange(next);
      setEditing(null);
    } catch (e: any) {
      onError(e.message || '保存失败');
    }
  };

  return (
    <div className="flex h-full min-h-0 flex-col bg-white">
      {/* Row 1: Header Search + Add */}
      <div className="flex items-center gap-2.5 border-b border-black/[0.08] px-3.5 py-2.5">
        <div className="relative w-full max-w-[300px]">
          <Search className="pointer-events-none absolute left-2.5 top-[7px] h-3.5 w-3.5 text-neutral-400" />
          <input
            className="input pl-8"
            placeholder="搜索域名、IP、动作或备注..."
            value={search}
            onChange={(e) => setSearch(e.target.value)}
          />
        </div>
        <div className="flex-1" />
        <button
          type="button"
          className="btn-primary"
          onClick={() => {
            setEditingIsNew(true);
            setEditing({
              id: newId(),
              action: 'DOMAIN-SUFFIX',
              content: '',
              target: 'DIRECT',
              noResolve: true,
              src: false,
              enabled: true,
              note: '',
            });
          }}
        >
          <Plus className="h-3.5 w-3.5" />
          新增通用规则
        </button>
      </div>

      {/* Row 2: Preset Bar */}
      <div className="flex flex-wrap items-center gap-2 border-b border-black/[0.08] bg-neutral-50/80 px-3.5 py-2">
        <span className="text-[11px] font-medium text-neutral-500">一键预设：</span>
        <button type="button" className="btn btn-sm" disabled={applyingPreset !== null} onClick={() => void handlePreset('tailscale')}>
          {applyingPreset === 'tailscale' ? <Loader2 className="h-3 w-3 animate-spin" /> : <Network className="h-3 w-3" />} Tailscale 直连
        </button>
        <button type="button" className="btn btn-sm" disabled={applyingPreset !== null} onClick={() => void handlePreset('easytier')}>
          {applyingPreset === 'easytier' ? <Loader2 className="h-3 w-3 animate-spin" /> : <GitBranch className="h-3 w-3" />} EasyTier 直连
        </button>
        <button type="button" className="btn btn-sm" disabled={applyingPreset !== null} onClick={() => void handlePreset('lan')}>
          {applyingPreset === 'lan' ? <Loader2 className="h-3 w-3 animate-spin" /> : <Wifi className="h-3 w-3" />} 局域网直连
        </button>
        <button type="button" className="btn btn-sm" disabled={applyingPreset !== null} onClick={() => void handlePreset('quic')}>
          {applyingPreset === 'quic' ? <Loader2 className="h-3 w-3 animate-spin" /> : <Hand className="h-3 w-3" />} 全局禁 QUIC (UDP 443)
        </button>
      </div>

      {/* Grouped Inset List */}
      <div className="flex-1 overflow-y-auto">
        {!hasAny ? (
          <div className="flex h-full flex-col items-center justify-center gap-2.5 p-10 text-center">
            <ListChecks className="h-11 w-11 text-neutral-300" />
            <div className="text-[16px] font-medium text-neutral-800">
              {rule.config.generalRules.length === 0 ? '还没有通用规则' : '没有匹配的规则'}
            </div>
            <div className="text-[12px] text-neutral-500">
              {rule.config.generalRules.length === 0
                ? '可点击上方「一键预设」快速添加 Tailscale、EasyTier 或局域网直连。'
                : '尝试调整搜索词。'}
            </div>
          </div>
        ) : (
          <div>
            {GENERAL_CATEGORIES.map((cat) => {
              const items = rulesInCategory(cat.key);
              if (items.length === 0) return null;
              return (
                <section key={cat.key}>
                  <div className="sticky top-0 z-10 border-b border-black/[0.06] bg-neutral-100/90 px-4 py-1.5 text-[11px] font-semibold text-neutral-500 backdrop-blur">
                    {cat.label}
                  </div>
                  <div className="divide-y divide-black/[0.06]">
                    {items.map((item) => {
                      const isNode = nodeSet.has(item.target) && !rule.availableProxyGroups.includes(item.target);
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
                                onStateChange(await api.toggleGeneralRule(item.id));
                              } catch (e: any) {
                                onError(e.message);
                              }
                            }}
                          />
                          <div className="min-w-0 flex-1 space-y-0.5">
                            <div className="flex items-center gap-1.5">
                              <SmallBadge text={item.action} tone="indigo" />
                              {item.note && <span className="truncate text-[12px] font-medium text-neutral-800">{item.note}</span>}
                            </div>
                            <div className="truncate font-mono text-[11px] text-neutral-500">{classicalRuleLineForGeneral(item)}</div>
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
                                onStateChange(await api.deleteGeneralRule(item.id));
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
                </section>
              );
            })}
          </div>
        )}
      </div>

      {editing && (
        <GeneralRuleEditorModal
          rule={editing}
          isNew={editingIsNew}
          proxyGroups={rule.availableProxyGroups}
          nodes={rule.availableNodes}
          onSave={handleSave}
          onClose={() => setEditing(null)}
        />
      )}
    </div>
  );
}

function GeneralRuleEditorModal({
  rule: initial,
  isNew,
  proxyGroups,
  nodes,
  onSave,
  onClose,
}: {
  rule: GeneralRule;
  isNew: boolean;
  proxyGroups: string[];
  nodes: string[];
  onSave: (r: GeneralRule) => Promise<void> | void;
  onClose: () => void;
}) {
  const [draft, setDraft] = useState<GeneralRule>(initial);
  const [errors, setErrors] = useState<string[]>([]);
  const [saving, setSaving] = useState(false);
  const meta = GENERAL_ACTIONS.find((a) => a.value === draft.action);

  useEffect(() => {
    let active = true;
    const timer = window.setTimeout(() => {
      if (!draft.content.trim()) {
        if (active) setErrors(['匹配内容不能为空']);
        return;
      }
      api
        .validateRule('general', draft)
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

  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/30 p-4">
      <div className="flex max-h-[90vh] w-full max-w-[560px] flex-col overflow-hidden rounded-xl border border-black/[0.12] bg-[#f5f5f7] shadow-2xl">
        <div className="flex shrink-0 items-center justify-between border-b border-black/[0.08] bg-white px-4 py-3">
          <h3 className="text-[14px] font-semibold text-neutral-900">{isNew ? '新建通用规则' : '编辑通用规则'}</h3>
          <button type="button" className="btn-ghost" onClick={onClose}>
            <X className="h-4 w-4" />
          </button>
        </div>

        <div className="min-h-0 flex-1 space-y-3 overflow-y-auto p-4">
          <div className="card space-y-2.5 p-3.5">
            <div className="grid grid-cols-[96px_1fr] items-center gap-2">
              <span className="text-[12px] text-neutral-600">规则类型</span>
              <div className="min-w-0">
                <select
                  className="select w-full"
                  value={draft.action}
                  onChange={(e) => setDraft({ ...draft, action: e.target.value as GeneralRuleAction })}
                >
                  {GENERAL_CATEGORIES.map((cat) => (
                    <optgroup key={cat.key} label={cat.label}>
                      {GENERAL_ACTIONS.filter((a) => a.category === cat.key).map((a) => (
                        <option key={a.value} value={a.value}>{a.value}</option>
                      ))}
                    </optgroup>
                  ))}
                </select>
              </div>
            </div>

            <div className="grid grid-cols-[96px_1fr] items-center gap-2">
              <span className="text-[12px] text-neutral-600">匹配内容</span>
              <div className="min-w-0">
                <input
                  className="input font-mono"
                  placeholder={meta?.placeholder}
                  value={draft.content}
                  onChange={(e) => setDraft({ ...draft, content: e.target.value })}
                />
              </div>
            </div>

            <div className="grid grid-cols-[96px_1fr] items-center gap-2">
              <span className="text-[12px] text-neutral-600">目标策略</span>
              <div className="min-w-0">
                <TargetPicker value={draft.target} onChange={(target) => setDraft({ ...draft, target })} proxyGroups={proxyGroups} nodes={nodes} />
              </div>
            </div>

            {meta?.supportsNoResolve && (
              <div className="flex items-center justify-between pt-0.5">
                <span className="text-[12px] text-neutral-700">no-resolve（避免触发多余 DNS 解析）</span>
                <SwitchToggle checked={draft.noResolve} onChange={(noResolve) => setDraft({ ...draft, noResolve })} />
              </div>
            )}

            {meta?.supportsSrc && (
              <div className="flex items-center justify-between pt-0.5">
                <span className="text-[12px] text-neutral-700">src（匹配源 IP）</span>
                <SwitchToggle checked={draft.src} onChange={(src) => setDraft({ ...draft, src })} />
              </div>
            )}

            <div className="grid grid-cols-[96px_1fr] items-center gap-2">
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

          <div className="card space-y-1.5 p-3.5">
            <div className="text-[11px] font-semibold text-neutral-500">生成规则预览（classical 格式）</div>
            <div className="select-text break-all font-mono text-[12px] text-[#007aff]">
              {classicalRuleLineForGeneral(draft) || '—'}
            </div>
            {errors.length > 0 &&
              errors.map((err) => (
                <div key={err} className="flex items-center gap-1.5 text-[11px] text-red-600">
                  <AlertTriangle className="h-3.5 w-3.5 shrink-0" />
                  <span>{err}</span>
                </div>
              ))}
          </div>
        </div>

        <div className="flex shrink-0 justify-end gap-2 border-t border-black/[0.08] bg-white px-4 py-2.5">
          <button type="button" className="btn" disabled={saving} onClick={onClose}>取消</button>
          <button
            type="button"
            className="btn-primary"
            disabled={errors.length > 0 || !draft.content.trim() || saving}
            onClick={async () => {
              setSaving(true);
              try {
                await onSave({ ...draft, content: draft.content.trim() });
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
