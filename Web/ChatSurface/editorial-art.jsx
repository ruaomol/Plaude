import React,{useEffect,useRef,useState} from 'react';

// Newly authored Plaude website illustrations, 2026-11-17.
// These are maintained vector drawings, not exports or variants of CreativeHeroArtwork.
export const EDITORIAL_ART_KINDS=['writing','making','tools','engine','chat','code','teamwork','skills','connectors','plugins','documents','projects','schedule','question'];

function Drawing({kind}){
 switch(kind){
  case 'writing': return <>
   <path className="ea-sand" d="M58 43 C82 42 112 45 144 44 L151 162 C118 160 87 164 55 161 Z"/>
   <path d="M69 34 C93 32 124 35 155 34 L160 151 C129 150 95 154 65 151 Z"/>
   <path d="M82 59 Q107 57 131 59 M83 69 Q99 68 114 69"/>
   <path className="ea-writing-line" pathLength="1" d="M83 91 Q101 88 123 91"/>
   <path className="ea-writing-line ea-writing-line-two" pathLength="1" d="M84 106 Q111 104 137 106"/>
   <path className="ea-writing-line ea-writing-line-three" pathLength="1" d="M84 121 Q100 120 116 122"/>
   <g className="ea-pencil"><path className="ea-paper" d="m126 104 43-66 q3-5 8-2 l7 5 q4 3 0 8 l-43 65-17 9 Z"/><path className="ea-sand" d="m169 38 8-2 7 5-1 8-14-9 Z"/><path d="m129 103 12 11 m-13 0 3 5 m38-70-34 53"/></g>
  </>;
  case 'making': return <>
   <path className="ea-sand" d="M47 130 93 88 145 107 192 72 178 153 126 170 77 153 Z"/>
   <g className="ea-unfold"><path className="ea-paper" d="m47 125 18-66 55 16 63-28-7 83-53 31-42-20 Z"/><path d="m65 59 16 82 m39-66 3 86 m60-114-63 28"/><path className="ea-sand" d="m81 141 42 20-15-37-43-65 Z"/><path d="m95 83 8 28 m34-25 26-11 m-25 23 20-9"/></g>
   <g className="ea-spark"><path d="m193 35-2-12 m11 20 12-6 m-8 16 13 4 m-37-21-6-8"/><path className="ea-ink" d="m194 40 2 7 7 2-7 3-2 7-3-7-6-2 6-3 Z"/></g>
  </>;
  case 'tools': return <>
   <g className="ea-link-left"><path className="ea-sand" d="M111 65 C92 44 67 48 53 63 L39 80 C23 103 38 128 61 130 73 131 84 124 94 114 L114 94 C124 82 122 75 111 65 Z M98 76 C103 80 101 86 94 92 L78 109 C66 120 54 116 49 107 44 100 46 92 53 84 L67 69 C76 61 89 65 98 76 Z" fillRule="evenodd"/><path d="m47 81-4 7 M66 120q10 1 17-6"/></g>
   <g className="ea-link-right"><path d="M121 126 C140 146 165 146 181 130 L199 111 C217 92 204 65 181 64 169 63 157 71 146 82 L126 102 C117 111 115 119 121 126"/><path d="M137 115 C134 111 139 107 146 100 L161 84 C171 75 183 76 190 84 197 93 192 102 185 110 L170 125 C160 134 148 129 139 121"/><path className="ea-link-seam" d="m99 77 18 17"/></g>
  </>;
  case 'engine': return <>
   <path d="M57 163 Q121 160 188 163 M73 159 91 122 M166 160 150 123"/>
   <path className="ea-sand" d="M94 75 C107 69 136 68 151 75 L151 121 Q124 131 93 121 Z"/>
   <path d="M91 78 151 78 M91 120 151 120"/>
   <g className="ea-spool"><path className="ea-paper" d="M119 45 C144 42 164 61 166 86 167 112 149 132 124 135 99 136 78 115 78 91 77 68 96 46 119 45 Z"/><path d="M121 61 C138 59 151 74 150 90 151 106 138 120 122 120 105 120 92 108 92 91 90 75 104 62 121 61 Z"/><path className="ea-sand" d="M120 80 C127 79 132 84 132 91 132 98 127 102 121 102 114 102 110 96 110 90 110 84 114 80 120 80 Z"/><path d="m120 61 1 12 m28 17-11 1 m-17 19 1 10 m-29-29 10 1"/></g>
   <path d="M90 61 C61 57 47 76 48 102 L48 139 M160 70 C190 71 201 92 198 115 L196 135"/>
   <g className="ea-counterweight"><path className="ea-sand" d="m37 137 23 1 1 22-24 1 Z"/><path d="m44 144 9 1"/></g>
   <path className="ea-ink" d="M192 133q5-3 9 1l-1 10q-5 4-9-1Z"/>
  </>;
  case 'chat': return <>
   <g className="ea-chat-back"><path className="ea-sand" d="M94 45 Q140 39 192 47 L194 114 164 114 143 136 141 114 97 113 Z"/><path d="M108 64q32-2 67 1 M109 78q21 2 42 0"/></g>
   <g className="ea-chat-front"><path className="ea-paper" d="M46 80 Q89 75 139 80 L143 143 104 145 82 163 82 144 45 145 Z"/><path className="ea-sand" d="m122 79 17 1 2 19-19-1 Z"/><path d="m122 79 1 19 18 1 M61 103q23-2 43 0 M61 117q31 1 60-1 M61 130q16-1 28 0"/></g>
  </>;
  case 'code': return <>
   <path className="ea-sand" d="M46 64 Q82 45 121 65 158 44 194 58 L195 147 Q157 138 121 159 81 141 44 153 Z"/>
   <path className="ea-paper" d="M48 53 C74 42 102 45 121 58 141 44 168 38 190 46 L191 137 C168 129 142 138 121 149 96 136 73 133 47 142 Z"/>
   <path d="M121 58q-3 46 0 91 M55 150q35-9 65 9 37-17 67-13"/>
   <g className="ea-code-left"><path d="m83 79-15 13 15 13 M96 74l-6 37"/></g>
   <g className="ea-code-right"><path d="m153 73 16 13-15 14 M139 75l-2 27"/></g>
   <path d="m64 122 35 2 M140 118q18-4 36-3"/>
   <path className="ea-sand" d="m163 43 11-1 1 25-6-5-6 6 Z"/>
  </>;
  case 'teamwork': return <>
   <path className="ea-team-thread" d="M64 124 C65 91 89 96 119 76 147 59 181 89 177 126 174 155 141 146 118 143 96 140 71 152 64 124"/>
   <g className="ea-pebble-one"><path className="ea-sand" d="M42 109 C48 96 67 92 78 104 89 116 85 140 71 146 56 153 36 144 36 130 36 122 38 115 42 109 Z"/><path d="M47 113q5-7 13-7"/></g>
   <g className="ea-pebble-two"><path className="ea-paper" d="M104 42 C119 32 138 40 143 52 149 65 140 82 126 86 111 91 93 80 93 66 93 56 96 47 104 42 Z"/><path d="M105 53q6-7 14-6"/></g>
   <g className="ea-pebble-three"><path className="ea-paper" d="M167 105 C179 98 199 107 204 120 209 135 194 149 179 148 163 147 155 138 156 125 156 117 160 110 167 105 Z"/><path d="M171 115q8-4 15 1"/></g>
  </>;
  case 'skills': return <>
   <path className="ea-sand" d="M60 55 172 50 181 159 68 166 Z"/>
   <path className="ea-paper" d="M67 45 176 42 183 151 71 158 Z"/>
   <path d="M78 44 82 157 M70 59l15-1 M71 78l15-1 M72 97l15-1 M73 116l15-1 M74 135l15-1"/>
   <path className="ea-sand ea-index-tab" d="m176 60 18-1 1 18-17 1 Z"/>
   <path className="ea-paper" d="m178 88 19-1 1 17-19 2 Z m1 28 20-1 1 17-19 1 Z"/>
   <g className="ea-bookmark"><path className="ea-sand" d="m119 42 26-1 2 61-14-11-12 12 Z"/><path d="m128 51 1 28"/></g>
   <path d="m96 119 61-2 M96 132q19-1 35-1"/>
  </>;
  case 'connectors': return <>
   <path d="M29 146 C53 151 65 142 62 125 L61 107 M209 49 C186 44 173 54 177 73 L179 89"/>
   <g className="ea-plug-left"><path className="ea-sand" d="M55 83 Q76 81 94 84 L96 115 Q76 119 55 115 Z"/><path d="m95 90 17-1 m-16 18 16-1 M64 92l1 15 M73 92l1 15"/></g>
   <g className="ea-plug-right"><path className="ea-paper" d="M146 81 Q165 78 186 82 L187 115 Q165 117 146 115 Z"/><path d="m146 89-13 1 m13 16-13 1 M170 90l1 15 M179 90l1 15"/></g>
   <g className="ea-connection-tick"><path d="m117 69 1-9 m9 12 5-7 m-25 8-5-5"/></g>
  </>;
  case 'plugins': return <>
   <g className="ea-tool-wheel"><path className="ea-sand" d="M109 42 C111 34 128 34 132 42 L139 58 Q148 60 154 66 L172 62 C184 59 193 74 187 84 L175 99 Q177 109 172 116 L185 131 C193 141 182 155 171 151 L154 147 Q147 154 138 157 L134 174 C132 186 114 187 109 176 L102 159 Q92 157 86 150 L68 154 C55 156 47 141 55 131 L67 116 Q63 108 65 99 L53 85 C46 75 55 61 67 64 L86 68 Q93 60 102 58 Z"/><path className="ea-paper" d="M115 78 C132 74 146 85 147 101 148 118 135 130 120 129 104 128 93 117 94 103 94 90 102 80 115 78 Z"/><path d="m118 48 3 14 m43 13-12 8 m19 55-14-8 m-35 42-1-14 m-51-18 13-8 m-15-51 13 7"/></g>
   <path className="ea-ink" d="m116 97 8-1 3 7-6 7-8-4 Z"/>
  </>;
  case 'documents': return <>
   <path className="ea-sand" d="M60 54 164 46 180 159 73 170 Z"/>
   <path className="ea-paper" d="M70 44 173 52 166 165 61 157 Z"/>
   <g className="ea-document-page"><path className="ea-paper" d="M76 39 Q124 38 172 43 L166 153 Q116 149 68 153 Z"/><path d="M89 70q32-2 63 2 M88 86q25-1 46 1 M87 112q32-3 62 0 M86 126q23-2 42 0"/><path className="ea-sand" d="m140 99 13 1-1 13-13-1 Z"/></g>
   <g className="ea-document-clip"><path className="ea-ink" d="m107 33 29 1 3 18-35-1 Z"/><path d="M113 35 113 25 C114 17 131 18 131 25 L130 36 M113 49l-2 13q8 6 17 0l2-12"/></g>
  </>;
  case 'projects': return <>
   <path className="ea-sand" d="M35 68 Q35 59 44 59 L87 58 100 71 185 69 Q193 70 193 79 L190 156 42 160 Z"/>
   <g className="ea-project-papers"><path className="ea-paper" d="m63 50 109-6 7 91-111 4 Z"/><path className="ea-paper" d="m78 39 101 12-11 93-102-12 Z"/><path d="m90 61 52 6 M88 77l34 4 M86 96l14 2 M112 99l36 4"/><path className="ea-sand" d="m151 58 14 1-2 17-14-2 Z"/></g>
   <g className="ea-folder-front"><path className="ea-sand" d="M42 103 Q44 95 53 95 L198 92 Q207 92 204 102 L190 158 Q118 162 42 160 L28 112 Q25 103 34 103 Z"/><path d="M58 110q57-1 116-2 M60 150q38 1 70 0"/></g>
  </>;
  case 'schedule': return <>
   <path className="ea-sand" d="M89 35 C121 32 145 59 144 90 145 121 119 146 89 145 57 146 33 121 34 91 32 60 57 36 89 35 Z"/>
   <path className="ea-paper" d="M88 44 C115 41 137 63 135 90 136 116 116 138 89 137 63 138 41 117 43 92 41 66 61 45 88 44 Z"/>
   <path d="M89 53v7 M126 89l-7 1 M88 128v-7 M51 91l7-1"/>
   <g className="ea-clock-hand"><path d="m88 90 1-27 M88 90l24 12"/></g><path className="ea-ink" d="M85 88q4-3 7 0l-1 6-5 0Z"/>
   <g className="ea-calendar"><path className="ea-paper" d="M133 105 Q167 103 201 108 L199 168 132 166 Z"/><path className="ea-sand" d="M133 105 Q167 103 201 108 L201 124 132 121 Z"/><path d="m147 99 1 15 m36-13 1 15 M144 135l6 0 m12 1 6 0 m13 1 6 0 M143 151l6 0 m13 1 6 0"/><path d="M178 146q12-5 14 5 0 10-12 8-8-5-2-13"/></g>
  </>;
  case 'question': return <>
   <path className="ea-sand" stroke="none" d="M97 58 C75 64 64 85 70 107 74 123 88 138 107 141 91 131 88 118 88 105 87 85 94 71 111 62 Z"/>
   <g className="ea-question-ring"><path d="M150 64 C171 80 177 107 160 127 144 146 117 151 96 137 75 124 68 97 80 77 92 54 123 47 145 61"/><path d="M104 84 C104 73 122 67 132 77 142 89 128 96 121 102 Q117 107 118 114"/><path className="ea-ink" d="M116 124q3-2 6 0l0 5q-3 3-6 0Z"/></g>
  </>;
  default:return null;
 }
}

export function EditorialArt({kind}){
 const host=useRef(null),[playing,setPlaying]=useState(false),[reduced,setReduced]=useState(()=>matchMedia('(prefers-reduced-motion: reduce)').matches);
 useEffect(()=>{
  const element=host.current;if(!element)return;
  const preference=matchMedia('(prefers-reduced-motion: reduce)');let visible=false;
  const sync=()=>{setReduced(preference.matches);setPlaying(visible&&!document.hidden&&!preference.matches);};
  const observer=new IntersectionObserver(entries=>{visible=entries.at(-1)?.isIntersecting===true;sync();});
  observer.observe(element);document.addEventListener('visibilitychange',sync);preference.addEventListener('change',sync);
  return()=>{observer.disconnect();document.removeEventListener('visibilitychange',sync);preference.removeEventListener('change',sync);};
 },[]);
 return <span ref={host} className="editorial-illustration" data-editorial-kind={kind} data-playing={playing} data-reduced={reduced} aria-hidden="true"><svg viewBox="0 0 240 200" fill="none" focusable="false"><Drawing kind={kind}/></svg></span>;
}
