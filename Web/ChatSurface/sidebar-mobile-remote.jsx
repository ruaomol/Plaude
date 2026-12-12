import React from 'react';
import {ui} from './localization.mjs';

export function SidebarMobileRemote({Button,snapshot,anchorFor,onToggle}) {
 const remote=snapshot.mobileRemote;
 if(!remote)return null;
 const label=ui('手机远程'),active=remote.active===true;
 return <Button variant="ghost" size="sm" iconOnly tooltip={false}
  className="sidebar-mobile-remote" data-mobile-remote-toggle="" data-mobile-remote-active={active?'true':undefined}
  aria-label={label} aria-description={active?ui('可连接'):undefined}
  title={active?label+' · '+ui('可连接'):label} aria-haspopup="dialog" aria-expanded={remote.expanded===true}
  disabled={remote.enabled===false} onClick={event=>onToggle(anchorFor(event))}
  icon={<span className="sidebar-remote-icon" aria-hidden="true"><span/><span/></span>}/>;
}
