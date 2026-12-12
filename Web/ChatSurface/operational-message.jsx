import React from 'react';
import {ui} from './localization.mjs';

export function OperationalMessage({id, origin, children}) {
 return <section className="operational-message" data-message="" data-message-id={id} data-bot-operational-origin={origin} tabIndex={-1} aria-label={ui('系统')}>
  <div className="operational-message-bubble">
   <span className="operational-message-label" aria-hidden="true">{ui('系统')}</span>
   {children}
  </div>
 </section>;
}
