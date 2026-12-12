import React, {useId} from 'react';

const AG_ARCH_PATH = 'M12 3c-2 0-3.2 2.2-4.5 6.6-1 3.4-2.2 6.2-3.9 8.4-.7 1-.3 2.6 1.1 2.6 1.6 0 3.1-1.8 4.5-4.4 1-1.8 1.8-2.8 2.8-2.8s1.8 1 2.8 2.8c1.4 2.6 2.9 4.4 4.5 4.4 1.4 0 1.8-1.6 1.1-2.6-1.7-2.2-2.9-5-3.9-8.4C15.2 5.2 14 3 12 3Z';

export function ProviderThinkingMark({provider, size = 20, state = 'thinking', reduced = false, className = ''}) {
  const uid = useId().replace(/[^a-zA-Z0-9_-]/g, '');
  const active = !reduced && state !== 'settled';
  const mode = active ? state : 'settled';

  if (provider === 'codex') {
    const gradId = `pm-cdx-g-${uid}`;
    const auraId = `pm-cdx-a-${uid}`;
    const sheenId = `pm-cdx-s-${uid}`;
    const clipId = `pm-cdx-c-${uid}`;
    return <span
      className={`provider-thinking-mark pm-codex${active ? ' is-active' : ''}${className ? ' ' + className : ''}`}
      data-provider-mark="codex"
      data-mark-state={mode}
      data-reduced={reduced ? 'true' : undefined}
      style={{width: size, height: size}}
      aria-hidden="true">
      <svg viewBox="0 0 24 24" width={size} height={size} focusable="false">
        <defs>
          <linearGradient id={gradId} x1="0.18" y1="0.06" x2="0.78" y2="0.96">
            <stop offset="0%" stopColor="#A8B2FF"/>
            <stop offset="46%" stopColor="#7A8AF9"/>
            <stop offset="100%" stopColor="#3E51EE"/>
          </linearGradient>
          <radialGradient id={auraId} cx="50%" cy="50%" r="50%">
            <stop offset="0%" stopColor="#7A8AF9" stopOpacity="0.46"/>
            <stop offset="62%" stopColor="#5869F5" stopOpacity="0.16"/>
            <stop offset="100%" stopColor="#3E51EE" stopOpacity="0"/>
          </radialGradient>
          <linearGradient id={sheenId} x1="0" y1="0" x2="1" y2="1">
            <stop offset="0%" stopColor="#FFFFFF" stopOpacity="0"/>
            <stop offset="45%" stopColor="#FFFFFF" stopOpacity="0.34"/>
            <stop offset="55%" stopColor="#FFFFFF" stopOpacity="0.34"/>
            <stop offset="100%" stopColor="#FFFFFF" stopOpacity="0"/>
          </linearGradient>
          <clipPath id={clipId}>
            <circle cx="11.3" cy="6.6" r="4.55"/>
            <circle cx="15.9" cy="8.1" r="4.3"/>
            <circle cx="18.0" cy="12.8" r="4.05"/>
            <circle cx="14.3" cy="17.2" r="4.35"/>
            <circle cx="8.9" cy="16.5" r="4.15"/>
            <circle cx="5.9" cy="11.9" r="3.85"/>
            <circle cx="7.9" cy="8.1" r="3.7"/>
            <circle cx="12.0" cy="12.0" r="5.2"/>
          </clipPath>
        </defs>
        <circle className="pm-codex-aura" cx="12" cy="12" r="11.2" fill={`url(#${auraId})`}/>
        <g className="pm-codex-body">
          <g fill={`url(#${gradId})`}>
            <circle cx="11.3" cy="6.6" r="4.55"/>
            <circle cx="15.9" cy="8.1" r="4.3"/>
            <circle cx="18.0" cy="12.8" r="4.05"/>
            <circle cx="14.3" cy="17.2" r="4.35"/>
            <circle cx="8.9" cy="16.5" r="4.15"/>
            <circle cx="5.9" cy="11.9" r="3.85"/>
            <circle cx="7.9" cy="8.1" r="3.7"/>
            <circle cx="12.0" cy="12.0" r="5.2"/>
          </g>
          <g clipPath={`url(#${clipId})`}>
            <rect className="pm-codex-sheen" x="-16" y="-4" width="14" height="32" fill={`url(#${sheenId})`}/>
          </g>
          <path className="pm-codex-prompt" d="M8.2 9.4 10.6 12.1 8.2 14.8"/>
          <path className="pm-codex-cursor" d="M12.5 14.7h4.1"/>
        </g>
      </svg>
    </span>;
  }

  if (provider === 'antigravity') {
    const baseId = `pm-ag-b-${uid}`;
    const clipId = `pm-ag-c-${uid}`;
    const auraId = `pm-ag-a-${uid}`;
    const orbRedId = `pm-ag-r-${uid}`;
    const orbGoldId = `pm-ag-y-${uid}`;
    const orbGreenId = `pm-ag-g-${uid}`;
    return <span
      className={`provider-thinking-mark pm-antigravity${active ? ' is-active' : ''}${className ? ' ' + className : ''}`}
      data-provider-mark="antigravity"
      data-mark-state={mode}
      data-reduced={reduced ? 'true' : undefined}
      style={{width: size, height: size}}
      aria-hidden="true">
      <svg viewBox="0 0 24 24" width={size} height={size} focusable="false">
        <defs>
          <linearGradient id={baseId} x1="0.12" y1="0.06" x2="0.9" y2="0.92">
            <stop offset="0%" stopColor="#EA4335"/>
            <stop offset="28%" stopColor="#FBBC04"/>
            <stop offset="56%" stopColor="#34A853"/>
            <stop offset="80%" stopColor="#4285F4"/>
            <stop offset="100%" stopColor="#7C3AED"/>
          </linearGradient>
          <radialGradient id={auraId} cx="50%" cy="48%" r="50%">
            <stop offset="0%" stopColor="#4285F4" stopOpacity="0.34"/>
            <stop offset="58%" stopColor="#7C3AED" stopOpacity="0.14"/>
            <stop offset="100%" stopColor="#7C3AED" stopOpacity="0"/>
          </radialGradient>
          <radialGradient id={orbRedId} cx="50%" cy="50%" r="50%">
            <stop offset="0%" stopColor="#EA4335" stopOpacity="0.92"/>
            <stop offset="100%" stopColor="#EA4335" stopOpacity="0"/>
          </radialGradient>
          <radialGradient id={orbGoldId} cx="50%" cy="50%" r="50%">
            <stop offset="0%" stopColor="#FBBC04" stopOpacity="0.9"/>
            <stop offset="100%" stopColor="#FBBC04" stopOpacity="0"/>
          </radialGradient>
          <radialGradient id={orbGreenId} cx="50%" cy="50%" r="50%">
            <stop offset="0%" stopColor="#34A853" stopOpacity="0.9"/>
            <stop offset="100%" stopColor="#34A853" stopOpacity="0"/>
          </radialGradient>
          <clipPath id={clipId}>
            <path d={AG_ARCH_PATH}/>
          </clipPath>
        </defs>
        <ellipse className="pm-ag-shadow" cx="12" cy="21.6" rx="5.4" ry="1.15"/>
        <circle className="pm-ag-aura" cx="12" cy="11.6" r="10.4" fill={`url(#${auraId})`}/>
        <g className="pm-ag-float">
          <path fill={`url(#${baseId})`} d={AG_ARCH_PATH}/>
          {active && <g clipPath={`url(#${clipId})`}>
            <circle className="pm-ag-orb pm-ag-orb-red" cx="8" cy="7" r="7.4" fill={`url(#${orbRedId})`}/>
            <circle className="pm-ag-orb pm-ag-orb-gold" cx="15" cy="9" r="7.2" fill={`url(#${orbGoldId})`}/>
            <circle className="pm-ag-orb pm-ag-orb-green" cx="12" cy="17" r="7.6" fill={`url(#${orbGreenId})`}/>
          </g>}
        </g>
      </svg>
    </span>;
  }

  return null;
}
