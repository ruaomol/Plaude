import React,{useContext} from 'react';
import {TurnMark} from '@reference/status-mark';
import {RendererEnvironment} from './renderer-host.jsx';
// Use the original classic mark and sprite player, including its 20px layout,
// thinking/writing states, SVG strips and WAAPI stepped frame timing.
export function NativeStatusSpark(props){const {reduced}=useContext(RendererEnvironment);return <TurnMark {...props} mark="classic" blocked={Boolean(reduced)}/>;}
