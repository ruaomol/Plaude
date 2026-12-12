import React from 'react';
import {Hl as ReferenceIcon} from '@reference/sidebar-ui';

// Keep each snapshot's real icon renderer and variable-font motion. The shell
// supplies a small hover cue only for glyphs without an original ANIM axis.
export function SidebarIcon({component:Icon=ReferenceIcon,name,...props}) {
  return <span className="sidebar-glyph" data-sidebar-glyph={name} aria-hidden="true"><Icon name={name} animated {...props}/></span>;
}
