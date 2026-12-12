import React,{useContext} from 'react';
import {oi as ShimmerText} from '@reference/shimmer';
import {RendererEnvironment} from './renderer-host.jsx';
export function Shimmer({active=true,paused=false,children,...props}){
  const {reduced}=useContext(RendererEnvironment);
  return <ShimmerText {...props} active={active&&!reduced} paused={paused} variant="secondary">{children}</ShimmerText>;
}
