import type { SVGProps } from 'react'
import { withBase } from '~/lib/base'

/**
 * Official Graph silhouette mark from Graph/Resources/AppIcon.icon/Assets/logo.svg
 * Filled solid rounded pentagon matching Apple Icon Composer's rendered app icon.
 */
export function GraphMark({
  className = 'w-5 h-5',
  ...props
}: SVGProps<SVGSVGElement>) {
  return (
    <svg
      viewBox="0 0 1024 1024"
      fill="none"
      aria-hidden="true"
      className={className}
      {...props}
    >
      <path
        d="M480.597 94.0798C441.615 81.0729 399.249 82.5684 361.281 98.2917C323.313 114.015 292.293 142.91 273.92 179.669L103.253 521.003C84.6515 558.209 80.2783 600.928 90.9558 641.131C101.633 681.335 126.626 716.254 161.237 739.328L417.237 909.994C445.274 928.688 478.217 938.664 511.915 938.664C545.612 938.664 578.555 928.688 606.592 909.994L862.592 739.328C893.734 718.563 917.186 688.136 929.337 652.733C941.487 617.33 941.662 578.915 929.835 543.403L844.501 287.403C836.123 262.265 822.007 239.423 803.27 220.687C784.534 201.95 761.693 187.834 736.555 179.456L480.597 94.0798Z"
        fill="currentColor"
      />
    </svg>
  )
}

/**
 * Official compiled macOS AppIcon rendered directly from Graph/Resources/AppIcon.icon.
 * Shows Default Light (white Liquid Glass squircle + cobalt blue pentagon) by default,
 * switching cleanly to Dark (charcoal squircle + off-white pentagon) in dark theme.
 */
export function GraphAppIcon({
  size = 64,
  variant = 'adaptive',
  className = '',
}: {
  size?: number
  variant?: 'adaptive' | 'light' | 'dark'
  className?: string
}) {
  if (variant === 'light') {
    return (
      <img
        src={withBase('/icon-light.png')}
        alt="Graph app icon"
        width={size}
        height={size}
        className={`shrink-0 select-none drop-shadow-[0_10px_22px_rgba(0,0,0,0.16)] ${className}`}
        style={{ width: size, height: size }}
      />
    )
  }

  if (variant === 'dark') {
    return (
      <img
        src={withBase('/icon-dark.png')}
        alt="Graph app icon"
        width={size}
        height={size}
        className={`shrink-0 select-none drop-shadow-[0_12px_24px_rgba(0,0,0,0.42)] ${className}`}
        style={{ width: size, height: size }}
      />
    )
  }

  return (
    <span
      className={`relative inline-block shrink-0 select-none ${className}`}
      style={{ width: size, height: size }}
    >
      <img
        src={withBase('/icon-light.png')}
        alt="Graph app icon"
        width={size}
        height={size}
        className="app-icon-light w-full h-full"
        style={{ filter: `drop-shadow(0 ${Math.round(size * 0.08)}px ${Math.round(size * 0.16)}px rgba(0,22,120,0.14))` }}
      />
      <img
        src={withBase('/icon-dark.png')}
        alt="Graph app icon"
        width={size}
        height={size}
        className="app-icon-dark w-full h-full"
        style={{ filter: `drop-shadow(0 ${Math.round(size * 0.1)}px ${Math.round(size * 0.18)}px rgba(0,0,0,0.45))` }}
      />
    </span>
  )
}

export function ArrowDownIcon({ className = 'w-4 h-4' }: { className?: string }) {
  return (
    <svg viewBox="0 0 16 16" fill="none" className={className} aria-hidden="true">
      <path
        d="M8 2.75v9.5m0 0-3.75-3.75M8 12.25l3.75-3.75"
        stroke="currentColor"
        strokeWidth="1.65"
        strokeLinecap="round"
        strokeLinejoin="round"
      />
    </svg>
  )
}

export function ArrowUpRightIcon({ className = 'w-3 h-3' }: { className?: string }) {
  return (
    <svg viewBox="0 0 12 12" fill="none" className={className} aria-hidden="true">
      <path
        d="M3.5 8.5 8.5 3.5m0 0H4.5m4 0v4"
        stroke="currentColor"
        strokeWidth="1.25"
        strokeLinecap="round"
        strokeLinejoin="round"
      />
    </svg>
  )
}

export function GitHubIcon({ className = 'w-4 h-4' }: { className?: string }) {
  return (
    <svg viewBox="0 0 16 16" fill="currentColor" className={className} aria-hidden="true">
      <path d="M8 0C3.58 0 0 3.58 0 8a8 8 0 0 0 5.47 7.59c.4.07.55-.17.55-.38 0-.19-.01-.82-.01-1.49-2.01.37-2.53-.49-2.69-.94-.09-.23-.48-.94-.82-1.13-.28-.15-.68-.52-.01-.53.63-.01 1.08.58 1.23.82.72 1.21 1.87.87 2.33.66.07-.52.28-.87.51-1.07-1.78-.2-3.64-.89-3.64-3.95 0-.87.31-1.59.82-2.15-.08-.2-.36-1.02.08-2.12 0 0 .67-.21 2.2.82a7.6 7.6 0 0 1 4 0c1.53-1.04 2.2-.82 2.2-.82.44 1.1.16 1.92.08 2.12.51.56.82 1.27.82 2.15 0 3.07-1.87 3.75-3.65 3.95.29.25.54.73.54 1.48 0 1.07-.01 1.93-.01 2.2 0 .21.15.46.55.38A8 8 0 0 0 16 8c0-4.42-3.58-8-8-8Z" />
    </svg>
  )
}

export function HeartIcon({ className = 'w-3.5 h-3.5' }: { className?: string }) {
  return (
    <svg viewBox="0 0 16 16" fill="currentColor" className={className} aria-hidden="true">
      <path d="M8 14s-5.5-3.4-5.5-7.4A3.3 3.3 0 0 1 8 4.4a3.3 3.3 0 0 1 5.5 2.2C13.5 10.6 8 14 8 14Z" />
    </svg>
  )
}

export function KofiIcon({ className = 'w-3.5 h-3.5' }: { className?: string }) {
  return (
    <svg viewBox="0 0 24 24" fill="currentColor" className={className} aria-hidden="true">
      <path d="M18.5 3H6a2 2 0 0 0-2 2v5.71c0 3.83 2.95 7.18 6.78 7.29 3.96.12 7.22-3.06 7.22-7V9h.5a3.5 3.5 0 0 0 0-7ZM16 5v3H6V5h10Zm2.5 3H18V5h.5a1.5 1.5 0 0 1 0 3ZM4 19h16v2H4v-2Z" />
    </svg>
  )
}

/** 1px monoline capability icons */
export function MonoIcon({
  name,
  className = 'w-12 h-12',
}: {
  name:
    | 'native'
    | 'speed'
    | 'keyboard'
    | 'syntax'
    | 'git'
    | 'lock'
    | 'worktree'
    | 'updates'
    | 'terminal'
    | 'layers'
    | 'sparkles'
    | 'launch'
    | 'search'
    | 'history'
  className?: string
}) {
  const stroke = {
    stroke: 'currentColor',
    strokeWidth: 1.15,
    strokeLinecap: 'round' as const,
    strokeLinejoin: 'round' as const,
    vectorEffect: 'non-scaling-stroke' as const,
  }

  switch (name) {
    case 'native':
      return (
        <svg viewBox="0 0 48 48" fill="none" className={className} aria-hidden="true">
          <rect x="7" y="10" width="34" height="24" rx="4" {...stroke} />
          <path d="M7 17h34" {...stroke} />
          <path d="M25 24l10 5-4 2-2 4-4-11Z" {...stroke} />
        </svg>
      )
    case 'speed':
      return (
        <svg viewBox="0 0 48 48" fill="none" className={className} aria-hidden="true">
          <circle cx="24" cy="24" r="15" {...stroke} />
          <path d="M24 24l7-8" {...stroke} />
          <path d="M13 24h2m18 0h2M24 13v2m-7.8 1.2 1.4 1.4m12.8 0 1.4-1.4" {...stroke} />
          <circle cx="24" cy="24" r="1.5" fill="currentColor" />
        </svg>
      )
    case 'keyboard':
      return (
        <svg viewBox="0 0 48 48" fill="none" className={className} aria-hidden="true">
          <path
            d="M19 19v10m10-10v10M19 19h10M19 29h10M19 19h-3.5a3.5 3.5 0 1 1 3.5-3.5V19Zm10 0h3.5a3.5 3.5 0 1 0-3.5-3.5V19ZM19 29h-3.5a3.5 3.5 0 1 0 3.5 3.5V29Zm10 0h3.5a3.5 3.5 0 1 1-3.5 3.5V29Z"
            {...stroke}
          />
        </svg>
      )
    case 'syntax':
      return (
        <svg viewBox="0 0 48 48" fill="none" className={className} aria-hidden="true">
          <path d="M18 16l-8 8 8 8M30 16l8 8-8 8M26 12l-4 24" {...stroke} />
        </svg>
      )
    case 'git':
      return (
        <svg viewBox="0 0 48 48" fill="none" className={className} aria-hidden="true">
          <circle cx="15" cy="14" r="4" {...stroke} />
          <circle cx="15" cy="34" r="4" {...stroke} />
          <circle cx="33" cy="22" r="4" {...stroke} />
          <path d="M15 18v12m18-4c0 6-4 8-14 8" {...stroke} />
        </svg>
      )
    case 'lock':
      return (
        <svg viewBox="0 0 48 48" fill="none" className={className} aria-hidden="true">
          <rect x="12" y="21" width="24" height="17" rx="4" {...stroke} />
          <path d="M17 21v-4a7 7 0 1 1 14 0v4" {...stroke} />
          <circle cx="24" cy="29.5" r="2" {...stroke} />
        </svg>
      )
    case 'worktree':
      return (
        <svg viewBox="0 0 48 48" fill="none" className={className} aria-hidden="true">
          <rect x="9" y="10" width="13" height="13" rx="3" {...stroke} />
          <rect x="26" y="10" width="13" height="13" rx="3" {...stroke} />
          <rect x="17.5" y="26" width="13" height="13" rx="3" {...stroke} />
          <path d="M15.5 23v3.5h8.5m8.5-3.5v3.5H24" {...stroke} />
        </svg>
      )
    case 'updates':
      return (
        <svg viewBox="0 0 48 48" fill="none" className={className} aria-hidden="true">
          <path d="M36 24a12 12 0 1 1-3.5-8.5" {...stroke} />
          <path d="M36 11v7h-7" {...stroke} />
          <path d="M24 19v10m0 0-3.5-3.5M24 29l3.5-3.5" {...stroke} />
        </svg>
      )
    case 'terminal':
      return (
        <svg viewBox="0 0 48 48" fill="none" className={className} aria-hidden="true">
          <rect x="7" y="11" width="34" height="26" rx="5" {...stroke} />
          <path d="M15 20l5 4-5 4m9 0h8" {...stroke} />
        </svg>
      )
    case 'layers':
      return (
        <svg viewBox="0 0 48 48" fill="none" className={className} aria-hidden="true">
          <rect x="10" y="18" width="18" height="18" rx="3.5" {...stroke} />
          <rect x="15" y="14" width="18" height="18" rx="3.5" {...stroke} />
          <rect x="20" y="10" width="18" height="18" rx="3.5" {...stroke} />
        </svg>
      )
    case 'sparkles':
      return (
        <svg viewBox="0 0 48 48" fill="none" className={className} aria-hidden="true">
          <path
            d="M24 10l2.8 8.2L35 21l-8.2 2.8L24 32l-2.8-8.2L13 21l8.2-2.8L24 10Z"
            {...stroke}
          />
          <path d="M36 29l1.2 3.3L40.5 33.5l-3.3 1.2L36 38l-1.2-3.3-3.3-1.2 3.3-1.2L36 29Z" {...stroke} />
        </svg>
      )
    case 'launch':
      return (
        <svg viewBox="0 0 48 48" fill="none" className={className} aria-hidden="true">
          <path
            d="M25 13H15a5 5 0 0 0-5 5v15a5 5 0 0 0 5 5h15a5 5 0 0 0 5-5V23"
            {...stroke}
          />
          <path d="M23 25 36 12" {...stroke} />
          <path d="M28 12h8v8" {...stroke} />
        </svg>
      )
    case 'search':
      return (
        <svg viewBox="0 0 48 48" fill="none" className={className} aria-hidden="true">
          <circle cx="21.5" cy="21.5" r="10.5" {...stroke} />
          <path d="M29.2 29.2 38 38" {...stroke} />
          <path d="M18 21.5h7m-3.5-3.5v7" {...stroke} />
        </svg>
      )
    case 'history':
      return (
        <svg viewBox="0 0 48 48" fill="none" className={className} aria-hidden="true">
          <path d="M12.5 24a11.5 11.5 0 1 0 3.4-8.2L12 19.5" {...stroke} />
          <path d="M12 12.5v7h7" {...stroke} />
          <path d="M24 18v6.5l4.5 2.5" {...stroke} />
        </svg>
      )
  }
}

export function AppleIcon({ className = 'w-3.5 h-4' }: { className?: string }) {
  return (
    <svg viewBox="0 12 14 17" fill="currentColor" className={className} aria-hidden="true">
      <path d="m13.0729 17.6825a3.61 3.61 0 0 0 -1.7248 3.0365 3.5132 3.5132 0 0 0 2.1379 3.2223 8.394 8.394 0 0 1 -1.0948 2.2618c-.6816.9812-1.3943 1.9623-2.4787 1.9623s-1.3633-.63-2.613-.63c-1.2187 0-1.6525.6507-2.644.6507s-1.6834-.9089-2.4787-2.0243a9.7842 9.7842 0 0 1 -1.6628-5.2776c0-3.0984 2.014-4.7405 3.9969-4.7405 1.0535 0 1.9314.6919 2.5924.6919.63 0 1.6112-.7333 2.8092-.7333a3.7579 3.7579 0 0 1 3.1604 1.5802zm-3.7284-2.8918a3.5615 3.5615 0 0 0 .8469-2.22 1.5353 1.5353 0 0 0 -.031-.32 3.5686 3.5686 0 0 0 -2.3445 1.2084 3.4629 3.4629 0 0 0 -.8779 2.1585 1.419 1.419 0 0 0 .031.2892 1.19 1.19 0 0 0 .2169.0207 3.0935 3.0935 0 0 0 2.1586-1.1368z" />
    </svg>
  )
}
