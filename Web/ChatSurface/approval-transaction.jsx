import React, {useRef, useState} from 'react';
import {ui} from './localization.mjs';

export function ApprovalTransaction({Card, prompt, disabled=false, reduced=false, commit}) {
  const [busyID,setBusyID]=useState(null);
  const [error,setError]=useState('');
  const inFlight=useRef(false);

  async function choose(id) {
    if(disabled||inFlight.current||!prompt.options.some(option=>option.id===id))return;
    inFlight.current=true;
    setBusyID(id);
    setError('');
    try {
      await commit(prompt.id,id);
    } catch(failure) {
      setError(failure.message||ui('操作未完成，请重试。'));
      setBusyID(null);
      inFlight.current=false;
    }
  }

  return <Card prompt={prompt} disabled={disabled} busyID={busyID} error={error} onChoose={choose} reduced={reduced}/>;
}
