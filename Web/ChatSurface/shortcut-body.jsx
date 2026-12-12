import {ui} from './localization.mjs';
import React from 'react';
import {ShortcutSection,ShortcutRow} from '@reference/shortcuts';
// Native bindings replace the original app's command registry. Presentation is
// its actual section, row, separator and Shortcut component, with real commands.
const groups=[
  ['通用',[
    ['搜索对话','cmd+k'],['新建对话','cmd+n'],
    ['新建 Code 会话','cmd+shift+n'],['关闭窗口','cmd+w'],['打开文件夹','cmd+o'],
    ['键盘快捷键','cmd+/'],['设置','cmd+,']
  ]],
  ['导航',[
    ['上一个已打开的会话','cmd+shift+['],['下一个已打开的会话','cmd+shift+]'],
    ['显示或隐藏侧栏（对话与 Code）','cmd+b'],
    ['任务侧栏 / 工作区（对话与 Code）','cmd+alt+i']
  ]],
  ['对话中',[
    ['发送消息','enter'],['在消息中换行','shift+enter'],['语音输入','cmd+d'],
    ['停止回复或关闭浮层','esc'],['导出对话','cmd+shift+e']
  ]],
  ['Code',[
    ['切换侧聊','cmd+;'],['关闭当前分屏','cmd+ctrl+w'],['回复时加入队列','cmd+enter']
  ]],
  ['小 C（全局快捷键）',[
    ['打开小 C 输入','ctrl+alt+space'],['打开 Plaude 主窗口','ctrl+alt+enter']
  ]]
];
export function NativeShortcutBody(){return <>{groups.map(([title,rows],index)=><div key={title}><ShortcutSection first={index===0}>{ui(title)}</ShortcutSection>{rows.map(([label,shortcut])=><ShortcutRow key={shortcut} shortcut={shortcut}>{ui(label)}</ShortcutRow>)}</div>)}</>;}
