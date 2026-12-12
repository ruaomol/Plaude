import React from 'react';
import {qa as Menu} from '@reference/sidebar-ui';
import {AntigravitySymbol} from './antigravity-symbol.jsx';
import {formatInterfaceMessage,ui} from './localization.mjs';
import permissionIcons from './antigravity-permissions-icons.json' with {type:'json'};

// Antigravity Hub 2.34.0 jL, Y5c, b6c. Native provides the available choices and their IDs.
const presets={
  request_review:{label:'Request Review',description:'Every command requires approval.',icon:'visibility'},
  default:{label:'Default',description:'Ask before sensitive operations.',icon:'lock'},
  auto:{label:'Auto',description:'Automatically decide if commands run.',icon:'shield'},
  turbo:{label:'Turbo',description:'Run all commands without restrictions.',icon:'gpp_maybe'},
};
const text=defaultMessage=>formatInterfaceMessage({defaultMessage});
const presetFor=option=>option&&Object.hasOwn(presets,option.preset)?presets[option.preset]:null;

function PermissionIcon({name,size}) {
  const glyph=permissionIcons.icons[name];
  if(!glyph)return <AntigravitySymbol name={name} size={size}/>;
  return <svg data-ag-symbol={name} width={size} height={size} viewBox={glyph.viewBox} fill="currentColor" aria-hidden="true" focusable="false">
    <path d={glyph.path}/>
  </svg>;
}

export function AntigravityPermissionsTrigger({options=[],selected,defaultPreset,open=false,disabled=false,onClick}) {
  const active=options.find(option=>option.id===selected)||options.find(option=>option.preset===defaultPreset);
  const preset=presetFor(active);
  const label=preset?text(preset.label):ui('权限模式');
  return <button type="button" className="ag-permissions-trigger" data-testid="permissions-selector-trigger"
    aria-label={ui('选择权限模式')+' · '+label} aria-haspopup="menu" aria-expanded={open} disabled={disabled} onClick={onClick}>
    <PermissionIcon name={preset?.icon||'lock'} size={14}/><span>{label}</span>
    {!disabled&&<PermissionIcon name="keyboard_arrow_down" size={14}/>}
  </button>;
}

export function AntigravityPermissionsMenu({options=[],selected,defaultPreset,scopeLabel,scopeDescription,defaultDescription,onChoose,disabled=false}) {
  const heading=scopeLabel?text(scopeLabel):undefined;
  return <div className="ag-permissions-group" role="group" aria-label={heading||ui('选择权限模式')} data-testid="permissions-project-options">
    {scopeLabel&&<div className="ag-permissions-heading">
      <span>{heading}</span>
      {scopeDescription&&<span role="img" title={scopeDescription} aria-label={scopeDescription}>
        <PermissionIcon name="info" size={13}/>
      </span>}
    </div>}
    {options.map(option=>{
      const preset=presetFor(option);
      if(!preset||typeof option.id!=='string'||!option.id)return null;
      const checked=selected!=null?selected===option.id:defaultPreset===option.preset;
      const showDefault=option.preset===defaultPreset&&Boolean(defaultDescription);
      const available=!disabled&&option.enabled===true;
      return <Menu.Item key={option.id} className="ag-permissions-item" role="menuitemradio"
        aria-checked={checked} data-checked-preset={checked||undefined}
        data-testid={'permissions-preset-option-'+option.preset} label={text(preset.label)}
        disabled={!available} disabledReason={option.reason}
        onClick={available?()=>onChoose(option.id):undefined}>
        <span className="ag-permissions-row">
          <PermissionIcon name={preset.icon} size={18}/>
          <span className="ag-permissions-text">
            <span className="ag-permissions-label">
              <span>{text(preset.label)}</span>
              {showDefault&&<span className="ag-permissions-default" data-testid="permissions-default-tag" title={defaultDescription}>
                {text('Default')}<PermissionIcon name="info" size={12}/>
              </span>}
            </span>
            <span className="ag-permissions-description">{text(preset.description)}</span>
          </span>
          <span className="ag-permissions-check" aria-hidden="true">{checked&&<PermissionIcon name="check" size={16}/>}</span>
        </span>
      </Menu.Item>;
    })}
  </div>;
}
