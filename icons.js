// 豪哥鮮遞 海鮮線條圖示（網站與後台共用）
window.HG_ICONS = {
  jar: '<path d="M20 14h24v7H20z"/><path d="M21 21c-4 3-5 6-5 10v19c0 4 3 7 7 7h18c4 0 7-3 7-7V31c0-4-1-7-5-10"/><path d="M16 34h32M16 46h32"/><path d="M26 40c3-2 9-2 12 0"/>',
  fish: '<path d="M7 32c8-11 22-15 34-10 4 2 8 6 11 10-3 4-7 8-11 10-12 5-26 1-34-10z"/><path d="M52 32l9-9v18z"/><path d="M30 23c2.5 5 2.5 13 0 18"/><circle cx="18" cy="29.5" r="1.8" fill="currentColor" stroke="none"/>',
  shrimp: '<path d="M46 12c-16-1-30 10-30 25 0 9 7 15 15 15h5"/><path d="M46 12c4 4 4 10 0 14-6-2-12 0-15 5"/><path d="M23 26l7 5M19 35l9 2M20 44l8-2"/><path d="M36 52l7 5M36 52l7-4"/><path d="M47 12l12-7M47 13l13 2"/>',
  squid: '<path d="M32 5c-8 8-11 18-11 29h22c0-11-3-21-11-29z"/><path d="M21 34l-7 5M43 34l7 5"/><path d="M25 34c0 8-2 14-5 21M29.5 34c0 8 0 14-1 23M34.5 34c0 8 0 14 1 23M39 34c0 8 2 14 5 21"/><circle cx="28" cy="27" r="1.6" fill="currentColor" stroke="none"/><circle cx="36" cy="27" r="1.6" fill="currentColor" stroke="none"/>',
  cuttle: '<ellipse cx="32" cy="24" rx="12" ry="17"/><path d="M20 22c-5 1-7 11-2 18M44 22c5 1 7 11 2 18"/><path d="M27 41c-1 6-3 11-6 16M32 41v17M37 41c1 6 3 11 6 16"/>',
  shell: '<path d="M9 41c0-15 10-27 23-27s23 12 23 27z"/><path d="M32 14v27M22 18l6 23M42 18l-6 23M14 28l12 13M50 28L38 41"/><path d="M26 41h12l-2 8h-8z"/>',
  crab: '<ellipse cx="32" cy="37" rx="14" ry="9"/><path d="M19 34l-8-6M45 34l8-6"/><path d="M11 28c-5-6 0-13 6-10-2 3-2 6 0 8M53 28c5-6 0-13-6-10 2 3 2 6 0 8"/><path d="M20 42l-7 5M23 45l-5 7M44 42l7 5M41 45l5 7"/><circle cx="28" cy="32" r="1.6" fill="currentColor" stroke="none"/><circle cx="36" cy="32" r="1.6" fill="currentColor" stroke="none"/>',
  roe: '<path d="M14 41c-4-4-4-10 0-14l16-15c4-4 10-4 14 0s4 10 0 14L28 41c-4 4-10 4-14 0z"/><path d="M12 43l-5 5M46 12l5-5"/><circle cx="25" cy="31" r="2"/><circle cx="31" cy="25" r="2"/><circle cx="34" cy="32" r="2"/>',
  seaweed: '<path d="M24 58c-6-10 6-16 0-26s6-16 0-25"/><path d="M38 58c6-10-6-16 0-26s-6-16 0-25"/><path d="M31 58c-2-8 2-13 0-19"/>',
  ball: '<path d="M9 55L55 9"/><circle cx="21" cy="43" r="7.5"/><circle cx="32" cy="32" r="7.5"/><circle cx="43" cy="21" r="7.5"/>',
  cake: '<ellipse cx="32" cy="29" rx="22" ry="12"/><path d="M10 29v6c0 7 10 12 22 12s22-5 22-12v-6"/><path d="M22 27l3 2M34 23l3 2M40 31l3 1M27 33l2 2"/>',
};
window.HG_ICON_NAMES = { fish: '鮮魚', shrimp: '蝦', squid: '小管・中卷', cuttle: '花枝', shell: '貝類', crab: '蟹', roe: '香腸', seaweed: '海菜', ball: '丸類', cake: '餅類' };
window.hgIcon = (k, cls) => '<svg class="' + (cls || 'ic') + '" viewBox="0 0 64 64" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">' + (window.HG_ICONS[k] || window.HG_ICONS.fish) + '</svg>';
