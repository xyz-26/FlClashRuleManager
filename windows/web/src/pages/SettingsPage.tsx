import React, { useEffect, useMemo, useRef, useState } from 'react';
import {
  ArrowDown,
  ArrowUp,
  Check,
  ChevronDown,
  ChevronRight,
  Code2,
  Copy,
  FileText,
  FolderOpen,
  Link2,
  RefreshCw,
  Sparkles,
  X,
  XCircle,
} from 'lucide-react';
import type { ArtifactsPreview, FullState } from '../types';
import { api } from '../api';
import { providerIdForTarget } from '../utils';
import { SwitchToggle, TargetBadge } from '../components/Badge';
import { ConfirmDialog } from '../components/ConfirmDialog';

interface Props {
  state: FullState;
  onStateChange: (next: FullState) => void;
  onError: (msg: string) => void;
  onToast: (msg: string) => void;
}

export function SettingsPage({ state, onStateChange, onError, onToast }: Props) {
  const { rule } = state;
  const [urlDraft, setUrlDraft] = useState(rule.config.controllerURL);
  const [secretDraft, setSecretDraft] = useState(rule.config.controllerSecret);
  const [showBindConfirm, setShowBindConfirm] = useState(false);
  const [showUnbindConfirm, setShowUnbindConfirm] = useState(false);
  const [showBridgeSource, setShowBridgeSource] = useState(false);
  const [bridgePreview, setBridgePreview] = useState<ArtifactsPreview | null>(null);
  const [yamlPreview, setYamlPreview] = useState<ArtifactsPreview | null>(null);
  const [copied, setCopied] = useState(false);
  const fileRef = useRef<HTMLInputElement>(null);

  useEffect(() => {
    setUrlDraft(rule.config.controllerURL);
  }, [rule.config.controllerURL]);

  useEffect(() => {
    setSecretDraft(rule.config.controllerSecret);
  }, [rule.config.controllerSecret]);

  useEffect(() => {
    if (showBridgeSource && !bridgePreview) {
      api.previewArtifacts().then(setBridgePreview).catch(() => {});
    }
  }, [showBridgeSource, bridgePreview]);

  const yamlSlotEntries = useMemo(() => {
    if (!yamlPreview?.rulesets) return [];
    const nodeByFile: Record<string, string> = {};
    for (const [node, idx] of Object.entries(rule.config.nodeSlotAssignments || {})) {
      nodeByFile[`frm-slot-${idx}.yaml`] = node;
    }
    return Object.keys(yamlPreview.rulesets)
      .filter((k) => /^frm-slot-\d+\.yaml$/.test(k) && (yamlPreview.rulesets[k] || '').trim() !== 'payload: []')
      .sort((a, b) => Number(a.match(/\d+/)?.[0] || 0) - Number(b.match(/\d+/)?.[0] || 0))
      .map((fileKey) => ({
        fileKey,
        nodeName: nodeByFile[fileKey] || fileKey.replace(/\.yaml$/, ''),
        yaml: yamlPreview.rulesets[fileKey],
      }));
  }, [yamlPreview, rule.config.nodeSlotAssignments]);

  const ready = rule.isControllerConnected && rule.mountedProviders.length > 0;
  const nodeSet = new Set(rule.availableNodes);

  const heroTitle = ready
    ? `已就绪 · ${rule.controllerVersion}（已挂载 ${rule.mountedProviders.length} 个规则集）`
    : rule.isControllerConnected
      ? `已连接 FlClash（${rule.controllerVersion}），等待挂载脚本`
      : '尚未连接到 FlClash 外部控制器';

  const heroSubtitle =
    rule.availableProxyGroups.length === 0 && rule.availableNodes.length === 0
      ? '接入后将自动同步策略组、具体节点与规则集，无需手动编辑配置。'
      : `策略组：${rule.availableProxyGroups.join(' · ')}${rule.availableNodes.length ? ` | 可选节点：${rule.availableNodes.length} 个` : ''}${rule.mountedProviders.length ? ` | 已挂载：${rule.mountedProviders.length} 个规则集` : ''}`;

  const handleCopyBridge = async () => {
    try {
      const data = bridgePreview || (await api.previewArtifacts());
      setBridgePreview(data);
      await navigator.clipboard.writeText(data.bridgeScript);
      setCopied(true);
      onToast('已复制 flclash-bridge.js 到剪贴板');
      window.setTimeout(() => setCopied(false), 1800);
    } catch (e: any) {
      onError(e.message);
    }
  };

  const handleImport = async (e: React.ChangeEvent<HTMLInputElement>) => {
    const file = e.target.files?.[0];
    if (!file) return;
    try {
      const text = await file.text();
      onStateChange(await api.importConfig(text));
    } catch (err: any) {
      onError(err.message);
    } finally {
      e.target.value = '';
    }
  };

  return (
    <div className="space-y-3.5">
      {/* Top Hero Card matching SettingsView.swift */}
      <div className="groupbox space-y-2.5">
        <div className="flex flex-wrap items-center gap-3">
          <div className="min-w-0 flex-1 space-y-0.5">
            <div className="flex items-center gap-2">
              <span className={`h-[9px] w-[9px] rounded-full ${ready ? 'bg-emerald-500' : 'bg-orange-500'}`} />
              <span className="text-[14px] font-semibold text-neutral-900">{heroTitle}</span>
            </div>
            <div className="truncate text-[11px] text-neutral-500">{heroSubtitle}</div>
          </div>

          <button
            type="button"
            className="btn-primary px-3.5 py-1.5"
            disabled={rule.isBinding || rule.isApplying}
            onClick={() => setShowBindConfirm(true)}
          >
            <Sparkles className="h-3.5 w-3.5" />
            {rule.isBinding ? '正在接入 FlClash...' : '一键自动接入 FlClash'}
          </button>
        </div>

        <div className="h-px bg-black/[0.06]" />

        <div className="flex flex-wrap items-center gap-2">
          <button
            type="button"
            className="btn btn-sm"
            onClick={async () => {
              try {
                onStateChange(await api.syncControllerFromFlClash());
              } catch (e: any) {
                onError(e.message);
              }
            }}
          >
            <RefreshCw className="h-3 w-3" /> 从 FlClash 自动读取
          </button>
          <button
            type="button"
            className="btn btn-sm"
            onClick={async () => {
              try {
                setYamlPreview(await api.previewArtifacts());
              } catch (e: any) {
                onError(e.message);
              }
            }}
          >
            <FileText className="h-3 w-3" /> 预览 YAML
          </button>
          <button
            type="button"
            className="btn btn-sm"
            onClick={async () => {
              try {
                await api.openDataDir();
              } catch (e: any) {
                onError(e.message);
              }
            }}
          >
            <FolderOpen className="h-3 w-3" /> 打开数据目录
          </button>
          <button
            type="button"
            className="btn-danger btn-sm"
            disabled={rule.isBinding || rule.isApplying}
            onClick={() => setShowUnbindConfirm(true)}
          >
            <XCircle className="h-3 w-3" /> 解除 FlClash 绑定
          </button>
          <div className="flex-1" />
          <span className="text-[10px] text-neutral-400">首次点击会备份数据库并短暂重启一次 FlClash，此后按 Ctrl+S 零重启热更新</span>
        </div>
      </div>

      {/* Middle 2-Column Grid */}
      <div className="grid grid-cols-1 gap-3.5 lg:grid-cols-2">
        <div className="space-y-1.5">
          <div className="flex items-center gap-1.5 px-1 text-[13px] font-semibold text-neutral-900">
            <Link2 className="h-3.5 w-3.5 text-[#007aff]" /> 外部控制器连接
          </div>
          <div className="groupbox space-y-2.5">
            <div className="space-y-1">
              <div className="text-[11px] font-medium text-neutral-500">控制器地址</div>
              <input className="input font-mono" value={urlDraft} onChange={(e) => setUrlDraft(e.target.value)} />
            </div>

            <div className="space-y-1">
              <div className="text-[11px] font-medium text-neutral-500">Secret（可选，已自动读取）</div>
              <input
                type="password"
                className="input font-mono"
                placeholder="如未设置密钥请留空"
                value={secretDraft}
                onChange={(e) => setSecretDraft(e.target.value)}
              />
            </div>

            <label className="flex items-center gap-2 text-[11px] text-neutral-700">
              <SwitchToggle
                checked={rule.config.closeAffectedConnectionsOnApply}
                onChange={async (checked) => {
                  try {
                    onStateChange(await api.toggleCloseAffected(checked));
                  } catch (e: any) {
                    onError(e.message);
                  }
                }}
              />
              <span>热更新时自动断开受影响的旧长连接</span>
            </label>

            <div>
              <button
                type="button"
                className="btn btn-sm"
                onClick={async () => {
                  try {
                    onStateChange(await api.updateControllerSettings(urlDraft, secretDraft));
                  } catch (e: any) {
                    onError(e.message);
                  }
                }}
              >
                保存并测试连接
              </button>
            </div>

            <div className="h-px bg-black/[0.06]" />

            <div className="flex flex-wrap items-center gap-2">
              <span className="text-[11px] text-neutral-500">配置备份：</span>
              <input ref={fileRef} type="file" accept=".json,application/json" className="hidden" onChange={handleImport} />
              <button type="button" className="btn btn-sm" onClick={() => fileRef.current?.click()}>
                导入 rules.json
              </button>
              <a href="/api/config/export?includeSecret=false" className="btn btn-sm">
                导出（不含密钥）
              </a>
            </div>
          </div>
        </div>

        <div className="space-y-1.5">
          <div className="flex items-center gap-1.5 px-1 text-[13px] font-semibold text-neutral-900">
            <ArrowUp className="h-3.5 w-3.5 text-[#007aff]" /> 规则集优先级顺序
          </div>
          <div className="groupbox space-y-2">
            <div className="text-[10px] text-neutral-500">排在越上方命中优先级越高（改动后需重跑一次「一键自动接入」）：</div>
            <div className="max-h-[168px] space-y-1 overflow-y-auto pr-1">
              {rule.config.bucketOrder.map((target, idx) => (
                <div key={target} className="flex items-center gap-2 py-0.5">
                  <span className="w-5 text-right font-mono text-[11px] text-neutral-400">{idx + 1}.</span>
                  <TargetBadge target={target} isNode={nodeSet.has(target) && !rule.availableProxyGroups.includes(target)} />
                  <span className="truncate font-mono text-[10px] text-neutral-400">{providerIdForTarget(target)}</span>
                  <div className="flex-1" />
                  <button
                    type="button"
                    className="btn-ghost p-0.5"
                    disabled={idx === 0}
                    onClick={async () => {
                      try {
                        onStateChange(await api.moveBucket(target, -1));
                      } catch (e: any) {
                        onError(e.message);
                      }
                    }}
                  >
                    <ArrowUp className="h-3 w-3" />
                  </button>
                  <button
                    type="button"
                    className="btn-ghost p-0.5"
                    disabled={idx === rule.config.bucketOrder.length - 1}
                    onClick={async () => {
                      try {
                        onStateChange(await api.moveBucket(target, 1));
                      } catch (e: any) {
                        onError(e.message);
                      }
                    }}
                  >
                    <ArrowDown className="h-3 w-3" />
                  </button>
                </div>
              ))}
            </div>

            <div className="h-px bg-black/[0.06]" />

            <div className="text-[10px] text-neutral-500">
              独立单节点规则：已启用免重启支持（当前使用 {Object.keys(rule.config.nodeSlotAssignments || {}).length}/
              {Math.max(rule.mountedSlotCount, rule.config.nodeSlotCount)} 个不同节点）
            </div>
          </div>
        </div>
      </div>

      {/* Collapsible Advanced Bridge Script matching SettingsView.swift */}
      <div className="groupbox">
        <div className="flex items-center gap-2">
          <button
            type="button"
            className="flex flex-1 items-center gap-1.5 text-left text-[12px] font-medium text-neutral-800"
            onClick={() => setShowBridgeSource((v) => !v)}
          >
            {showBridgeSource ? <ChevronDown className="h-3.5 w-3.5 text-neutral-400" /> : <ChevronRight className="h-3.5 w-3.5 text-neutral-400" />}
            <Code2 className="h-3.5 w-3.5 text-neutral-500" />
            <span>高级：flclash-bridge.js 桥接脚本源码</span>
          </button>
          <button type="button" className="btn btn-sm" onClick={handleCopyBridge}>
            {copied ? <Check className="h-3 w-3 text-emerald-600" /> : <Copy className="h-3 w-3" />}
            {copied ? '已复制' : '复制脚本'}
          </button>
        </div>

        {showBridgeSource && (
          <div className="mt-2.5 space-y-2">
            <div className="text-[10px] text-neutral-500">通常无需手动操作；如需在其他订阅中手动粘贴，可使用下方脚本。</div>
            <pre className="h-[180px] overflow-auto rounded-md border border-black/[0.1] bg-neutral-50 p-2.5 font-mono text-[11px] text-neutral-800">
              {bridgePreview?.bridgeScript || '正在加载...'}
            </pre>
          </div>
        )}
      </div>

      <ConfirmDialog
        open={showBindConfirm}
        title="确认自动接入 FlClash？"
        description="将自动备份 FlClash 的 database.sqlite 与 shared_preferences.json，必要时开启 127.0.0.1:9090 并生成随机密钥（已有配置原样保留），绑定桥接脚本后重新打开 FlClash。"
        confirmLabel="继续接入"
        onCancel={() => setShowBindConfirm(false)}
        onConfirm={async () => {
          setShowBindConfirm(false);
          try {
            onStateChange(await api.autoBind());
          } catch (e: any) {
            onError(e.message);
          }
        }}
      />

      <ConfirmDialog
        open={showUnbindConfirm}
        title="确认解除 FlClash 绑定？"
        description="将备份 FlClash 数据库，移除桥接脚本并还原绑定的订阅（本工具里的 rules.json 不会删除），随后重新打开 FlClash。"
        confirmLabel="解除绑定"
        danger
        onCancel={() => setShowUnbindConfirm(false)}
        onConfirm={async () => {
          setShowUnbindConfirm(false);
          try {
            onStateChange(await api.unbind());
          } catch (e: any) {
            onError(e.message);
          }
        }}
      />

      {yamlPreview && (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/30 p-4">
          <div className="flex h-[520px] max-h-[90vh] w-full max-w-[680px] flex-col overflow-hidden rounded-xl border border-black/[0.12] bg-white shadow-2xl">
            <div className="flex shrink-0 items-center justify-between border-b border-black/[0.08] px-4 py-3">
              <h3 className="text-[15px] font-semibold text-neutral-900">规则集 YAML 预览</h3>
              <button type="button" className="btn" onClick={() => setYamlPreview(null)}>
                关闭
              </button>
            </div>
            <div className="min-h-0 flex-1 space-y-3 overflow-y-auto p-4">
              {rule.allTargets.map((target) => {
                const id = providerIdForTarget(target);
                const yaml = yamlPreview.rulesets[`${id}.yaml`] || 'payload: []\n';
                return (
                  <div key={target} className="space-y-1">
                    <div className="flex items-center gap-2">
                      <TargetBadge target={target} isNode={nodeSet.has(target) && !rule.availableProxyGroups.includes(target)} />
                      <span className="font-mono text-[11px] text-neutral-400">{id}.yaml</span>
                    </div>
                    <pre className="select-text overflow-auto rounded-md border border-black/[0.08] bg-neutral-50 p-2.5 font-mono text-[11px] text-neutral-800">
                      {yaml}
                    </pre>
                  </div>
                );
              })}
              {yamlSlotEntries.map(({ fileKey, nodeName, yaml }) => (
                <div key={fileKey} className="space-y-1">
                  <div className="flex items-center gap-2">
                    <TargetBadge target={nodeName} isNode={true} />
                    <span className="font-mono text-[11px] text-neutral-400">{fileKey}</span>
                  </div>
                  <pre className="select-text overflow-auto rounded-md border border-black/[0.08] bg-neutral-50 p-2.5 font-mono text-[11px] text-neutral-800">
                    {yaml}
                  </pre>
                </div>
              ))}
            </div>
          </div>
        </div>
      )}
    </div>
  );
}
