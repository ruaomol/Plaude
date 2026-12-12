import React from 'react';
import {qa as Menu} from '@reference/sidebar-ui';
import {getInterfaceLocale,ui} from './localization.mjs';
import reference from './codex-permissions-icons.json' with {type:'json'};

// Released Codex Desktop jm8m.eH. Keep the runtime option ID independent of its presentation.
const copy={
  'en-US':{
    heading:'How should ChatGPT actions be approved?',learn:'Learn more',
    request:['Ask for approval','Always ask to edit external files and use the internet'],
    guardian:['Approve for me','Only ask for actions detected as potentially unsafe'],
    'full-access':['Full access','Unrestricted access to the internet and any file on your computer']
  },
  'zh-CN':{
    heading:'如何批准 ChatGPT 的操作？',learn:'了解更多',
    request:['请求批准','编辑外部文件和使用互联网时始终询问'],
    guardian:['帮我批准','仅对检测到的风险操作请求批准'],
    'full-access':['完全访问权限','可不受限制地访问互联网和你电脑上的任何文件','完全访问']
  },
  'ja-JP':{
    heading:'ChatGPT の操作をどのように承認しますか？',learn:'詳細を見る',
    request:['承認を求める','外部ファイルの編集とインターネットの利用には常に承認を求めます'],
    guardian:['承認を任せる','安全でない可能性が検出された操作のみ承認を求めます'],
    'full-access':['フルアクセス','インターネットとこのコンピュータ上のすべてのファイルに制限なくアクセスできます']
  }
};
const presets=new Set(['request','guardian','full-access']);

function PermissionIcon({name,size=16}) {
  const glyph=reference.icons[name];
  return <svg data-codex-permission-icon={name} width={size} height={size} viewBox={glyph.viewBox}
    fill="currentColor" aria-hidden="true" focusable="false">
    {glyph.paths.map(({d,fill,fillRule,clipRule})=><path key={d} d={d} fill={fill} fillRule={fillRule} clipRule={clipRule}/>)}
  </svg>;
}

export function CodexPermissionsTrigger({options=[],selected,open=false,disabled=false,onClick}) {
  const text=copy[getInterfaceLocale()];
  const active=options.find(option=>option.id===selected)?.preset;
  const preset=presets.has(active)?active:'request';
  const [label,,shortLabel=label]=text[preset];
  return <button type="button" className="codex-permissions-trigger" data-codex-permissions-trigger=""
    data-composer-navigation-target="permissions" data-codex-permission-preset={preset}
    aria-label={ui('选择权限模式')+' · '+shortLabel} aria-haspopup="menu" aria-expanded={open} disabled={disabled} onClick={onClick}>
    <span>{shortLabel}</span>
  </button>;
}

export function CodexPermissionsMenu({options=[],selected,disabled=false,onChoose,onLearnMore}) {
  const text=copy[getInterfaceLocale()];
  return <div className="codex-permissions-group" role="group" aria-label={text.heading}>
    <div className="codex-permissions-heading">
      <span>{text.heading}</span>
      {onLearnMore&&<button type="button" onClick={onLearnMore}>{text.learn}</button>}
    </div>
    {options.map(option=>{
      const {id,preset,enabled,reason}=option;
      if(!presets.has(preset)||typeof id!=='string'||!id)return null;
      const [label,description]=text[preset];
      const checked=selected===id;
      const warning=preset==='full-access';
      const available=!disabled&&enabled===true;
      return <Menu.Item key={id} className="codex-permissions-item" role="menuitemradio" aria-checked={checked}
        data-codex-permission-preset={preset} data-codex-permission-id={id} disabled={!available} disabledReason={reason} label={label}
        onClick={available?()=>onChoose(id):undefined}>
        <span className="codex-permissions-row">
          <PermissionIcon name={preset}/>
          <span className="codex-permissions-text">
            <span>{label}</span>
            <span className="codex-permissions-description">{description}</span>
          </span>
          {checked&&<PermissionIcon name={warning?'warning-check':'check'}/>}
        </span>
      </Menu.Item>;
    })}
  </div>;
}
