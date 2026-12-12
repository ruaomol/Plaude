import React,{createContext,useContext} from 'react';
export const IntelligentHost=createContext({send:async()=>false,files:[],surface:'chat',portal:null});
export const useIntelligentHost=()=>useContext(IntelligentHost);
