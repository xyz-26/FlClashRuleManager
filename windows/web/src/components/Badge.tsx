import React from 'react';
import { GitBranch } from 'lucide-react';

export function targetColorHex(target: string, isNode?: boolean): string {
  switch (target.toUpperCase()) {
    case 'DIRECT':
      return '#16a34a';
    case 'REJECT':
      return '#ea580c';
    case 'REJECT-DROP':
      return '#dc2626';
    default:
      return isNode ? '#0d9488' : '#007aff';
  }
}

export function TargetBadge({ target, isNode }: { target: string; isNode?: boolean }) {
  const upper = target.toUpperCase();
  let cls = 'bg-[#007aff]/12 text-[#007aff]';
  if (upper === 'DIRECT') cls = 'bg-emerald-500/14 text-emerald-700';
  else if (upper === 'REJECT') cls = 'bg-orange-500/14 text-orange-700';
  else if (upper === 'REJECT-DROP') cls = 'bg-red-500/14 text-red-700';
  else if (isNode) cls = 'bg-teal-500/14 text-teal-700';

  return (
    <span className={`inline-flex items-center gap-1 rounded-full px-2 py-0.5 text-[11px] font-semibold ${cls}`}>
      {isNode && <GitBranch className="h-2.5 w-2.5 shrink-0" />}
      <span className="max-w-[180px] truncate">{target}</span>
    </span>
  );
}

export function SmallBadge({
  text,
  tone = 'gray',
}: {
  text: string;
  tone?: 'gray' | 'slate' | 'blue' | 'indigo' | 'green' | 'amber' | 'orange' | 'red' | 'purple' | 'teal';
}) {
  const map: Record<string, string> = {
    gray: 'bg-neutral-500/12 text-neutral-600',
    slate: 'bg-neutral-500/12 text-neutral-600',
    blue: 'bg-[#007aff]/12 text-[#0066d6]',
    indigo: 'bg-indigo-500/12 text-indigo-700',
    green: 'bg-emerald-500/12 text-emerald-700',
    amber: 'bg-orange-500/12 text-orange-700',
    orange: 'bg-orange-500/12 text-orange-700',
    red: 'bg-red-500/12 text-red-700',
    purple: 'bg-purple-500/12 text-purple-700',
    teal: 'bg-teal-500/12 text-teal-700',
  };
  return (
    <span className={`inline-flex items-center rounded px-1.5 py-0.5 text-[10px] font-medium leading-tight ${map[tone] || map.gray}`}>
      {text}
    </span>
  );
}

export function ProbeDot({ state, title }: { state: string; title: string }) {
  const color =
    state === 'ok'
      ? 'bg-emerald-500'
      : state === 'warn'
        ? 'bg-orange-500'
        : state === 'bad'
          ? 'bg-red-500'
          : 'bg-neutral-300';
  return <span title={title} className={`inline-block h-2 w-2 rounded-full ${color}`} />;
}

export function SwitchToggle({
  checked,
  onChange,
  disabled,
  label,
}: {
  checked: boolean;
  onChange: (next: boolean) => void;
  disabled?: boolean;
  label?: string;
}) {
  return (
    <button
      type="button"
      role="switch"
      aria-checked={checked}
      aria-label={label}
      disabled={disabled}
      onClick={() => onChange(!checked)}
      className={`relative inline-flex h-[18px] w-[32px] shrink-0 items-center rounded-full transition-colors focus:outline-none focus:ring-2 focus:ring-[#007aff]/30 disabled:opacity-45 ${
        checked ? 'bg-[#007aff]' : 'bg-black/[0.18]'
      }`}
    >
      <span
        className={`inline-block h-[14px] w-[14px] transform rounded-full bg-white shadow-sm transition-transform ${
          checked ? 'translate-x-[16px]' : 'translate-x-[2px]'
        }`}
      />
    </button>
  );
}
