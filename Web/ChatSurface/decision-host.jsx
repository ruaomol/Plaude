import * as React from 'react';
import * as ReactDOM from 'react-dom';
import * as JSX from 'react/jsx-runtime';
export const reactFactory=()=>React;
export const jsxRuntime=JSX;
export const reactDOM=ReactDOM;
export const featureOff=()=>false;
export const nativeFullscreenStore={getState:()=>({isFullscreen:false})};
export const loadLocal=load=>load();
export const loadError=error=>error;
export const noMobileSheets=()=>Promise.resolve(null);
// Original lazy DOM placement checker; only the app-wide loading scheduler is
// replaced. No account, network, plugin or telemetry service is initialized.
export function registerLocalModule(options) {
  let pending=false,lastOutcome,promise;
  return {get pending(){return pending;},get lastOutcome(){return lastOutcome;},warm(){
    if(!promise){pending=true;promise=Promise.resolve().then(options.load).then(value=>{pending=false;lastOutcome='loaded';return value;},()=>{pending=false;lastOutcome='failed';});}
    return promise;
  }};
}

export {useIntl} from './sidebar-host.jsx';
