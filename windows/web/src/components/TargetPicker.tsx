import React, { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import { Check, ChevronsUpDown, Search, X } from 'lucide-react';
import { BUILT_IN_TARGETS } from '../utils';
import { TargetBadge, targetColorHex } from './Badge';

interface Props {
  value: string;
  onChange: (target: string) => void;
  proxyGroups: string[];
  nodes: string[];
}

interface PopoverCoords {
  width: number;
  left: number;
  top?: number;
  bottom?: number;
  listMaxHeight: number;
}

export function TargetPicker({ value, onChange, proxyGroups, nodes }: Props) {
  const [open, setOpen] = useState(false);
  const [search, setSearch] = useState('');
  const [coords, setCoords] = useState<PopoverCoords>({
    width: 320,
    left: 8,
    top: 8,
    listMaxHeight: 280,
  });
  const triggerRef = useRef<HTMLDivElement>(null);
  const popoverRef = useRef<HTMLDivElement>(null);

  const isSelectedNode =
    !BUILT_IN_TARGETS.includes(value.toUpperCase()) && !proxyGroups.includes(value) && nodes.includes(value);

  const updatePosition = useCallback(() => {
    const el = triggerRef.current;
    if (!el) return;
    const rect = el.getBoundingClientRect();
    const vw = window.innerWidth;
    const vh = window.innerHeight;
    const width = Math.min(320, vw - 16);

    let left = rect.left;
    if (left + width > vw - 8) {
      left = rect.right - width;
    }
    left = Math.max(8, Math.min(left, vw - width - 8));

    const spaceBelow = vh - rect.bottom - 12;
    const spaceAbove = rect.top - 12;
    const openDown = spaceBelow >= 260 || spaceBelow >= spaceAbove;
    const available = openDown ? spaceBelow : spaceAbove;
    const listMaxHeight = Math.max(120, Math.min(300, available - 48));

    if (openDown) {
      setCoords({ width, left, top: rect.bottom + 4, listMaxHeight });
    } else {
      setCoords({ width, left, bottom: vh - rect.top + 4, listMaxHeight });
    }
  }, []);

  useLayoutEffect(() => {
    if (!open) return;
    updatePosition();
  }, [open, updatePosition]);

  useEffect(() => {
    if (!open) return;
    const onDown = (e: MouseEvent) => {
      const target = e.target as Node;
      if (triggerRef.current?.contains(target)) return;
      if (popoverRef.current?.contains(target)) return;
      setOpen(false);
    };
    const onKey = (e: KeyboardEvent) => {
      if (e.key === 'Escape') setOpen(false);
    };
    const onScroll = (e: Event) => {
      if (popoverRef.current && e.target instanceof Node && popoverRef.current.contains(e.target)) {
        return;
      }
      updatePosition();
    };
    document.addEventListener('mousedown', onDown);
    document.addEventListener('keydown', onKey);
    window.addEventListener('resize', updatePosition);
    window.addEventListener('scroll', onScroll, true);
    return () => {
      document.removeEventListener('mousedown', onDown);
      document.removeEventListener('keydown', onKey);
      window.removeEventListener('resize', updatePosition);
      window.removeEventListener('scroll', onScroll, true);
    };
  }, [open, updatePosition]);

  const matches = useMemo(() => {
    const q = search.trim().toLowerCase();
    return (item: string) => !q || item.toLowerCase().includes(q);
  }, [search]);

  const filteredBuiltIns = BUILT_IN_TARGETS.filter(matches);
  const filteredGroups = proxyGroups.filter(matches);
  const filteredNodes = nodes.filter(matches);

  const select = (item: string) => {
    onChange(item);
    setOpen(false);
  };

  return (
    <div ref={triggerRef} className="relative inline-flex min-w-0 max-w-full">
      <button
        type="button"
        onClick={() => {
          setSearch('');
          setOpen((o) => !o);
        }}
        className="inline-flex min-w-0 max-w-full items-center gap-1.5 rounded-md border border-black/[0.14] bg-white px-1.5 py-0.5 shadow-[0_1px_1px_rgba(0,0,0,0.03)] transition hover:bg-neutral-50"
      >
        <div className="min-w-0 max-w-[200px]">
          <TargetBadge target={value || 'DIRECT'} isNode={isSelectedNode} />
        </div>
        <ChevronsUpDown className="h-3 w-3 shrink-0 text-neutral-400" />
      </button>

      {open &&
        createPortal(
          <div
            ref={popoverRef}
            className="fixed z-[120] overflow-hidden rounded-lg border border-black/[0.12] bg-white shadow-xl"
            style={{
              width: coords.width,
              left: coords.left,
              ...(coords.top !== undefined ? { top: coords.top } : {}),
              ...(coords.bottom !== undefined ? { bottom: coords.bottom } : {}),
            }}
          >
            <div className="flex items-center gap-2 border-b border-black/[0.08] bg-neutral-50 px-2.5 py-2">
              <Search className="h-3.5 w-3.5 shrink-0 text-neutral-400" />
              <input
                autoFocus
                className="w-full bg-transparent text-[12px] text-neutral-900 placeholder:text-neutral-400 focus:outline-none"
                placeholder="搜索策略组或具体节点..."
                value={search}
                onChange={(e) => setSearch(e.target.value)}
              />
              {search && (
                <button type="button" onClick={() => setSearch('')} className="text-neutral-400 hover:text-neutral-600">
                  <X className="h-3.5 w-3.5" />
                </button>
              )}
            </div>

            <div className="overflow-y-auto p-1.5" style={{ maxHeight: coords.listMaxHeight }}>
              {filteredBuiltIns.length > 0 && (
                <div className="mb-1">
                  <div className="px-2 py-1 text-[10px] font-semibold text-neutral-400">内置策略</div>
                  {filteredBuiltIns.map((item) => (
                    <PickerRow key={item} item={item} isNode={false} selected={value === item} onSelect={() => select(item)} />
                  ))}
                </div>
              )}

              {filteredGroups.length > 0 && (
                <div className="mb-1">
                  <div className="px-2 py-1 text-[10px] font-semibold text-neutral-400">策略组（{filteredGroups.length}）</div>
                  {filteredGroups.map((item) => (
                    <PickerRow key={item} item={item} isNode={false} selected={value === item} onSelect={() => select(item)} />
                  ))}
                </div>
              )}

              {filteredNodes.length > 0 && (
                <div>
                  <div className="px-2 py-1 text-[10px] font-semibold text-neutral-400">订阅具体节点（{filteredNodes.length}）</div>
                  {filteredNodes.map((item) => (
                    <PickerRow key={item} item={item} isNode={true} selected={value === item} onSelect={() => select(item)} />
                  ))}
                </div>
              )}

              {filteredBuiltIns.length === 0 && filteredGroups.length === 0 && filteredNodes.length === 0 && (
                <div className="py-6 text-center text-[11px] text-neutral-400">没有匹配的策略组或节点</div>
              )}
            </div>
          </div>,
          document.body
        )}
    </div>
  );
}

function PickerRow({
  item,
  isNode,
  selected,
  onSelect,
}: {
  item: string;
  isNode: boolean;
  selected: boolean;
  onSelect: () => void;
}) {
  return (
    <button
      type="button"
      onClick={onSelect}
      className={`flex w-full items-center gap-2 rounded px-2 py-1 text-left text-[12px] transition ${
        selected ? 'bg-[#007aff]/12 text-[#0064e0]' : 'text-neutral-800 hover:bg-neutral-100'
      }`}
    >
      <span className="h-[7px] w-[7px] shrink-0 rounded-full" style={{ backgroundColor: targetColorHex(item, isNode) }} />
      <span className="min-w-0 flex-1 truncate">{item}</span>
      {selected && <Check className="h-3.5 w-3.5 shrink-0 text-[#007aff]" />}
    </button>
  );
}
