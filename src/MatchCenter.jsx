import React, { useEffect, useState } from "react";
import { Trophy, Play, Clock3, ArrowLeftRight } from "lucide-react";

const COACHES = [
 {name:"Telê Santana",style:"Jogo ofensivo",attack:1.10,defense:.94,control:1.02},
 {name:"Mário Zagallo",style:"Equilíbrio e competitividade",attack:1.03,defense:1.04,control:1.04},
 {name:"Luiz Felipe Scolari",style:"Força e jogo direto",attack:1.02,defense:1.08,control:1.00},
 {name:"Tite",style:"Organização e pressão",attack:1.02,defense:1.07,control:1.06},
 {name:"Vanderlei Luxemburgo",style:"Técnica e criatividade",attack:1.08,defense:.97,control:1.05},
 {name:"Muricy Ramalho",style:"Compactação defensiva",attack:.97,defense:1.10,control:1.02},
 {name:"Cuca",style:"Intensidade e variação",attack:1.06,defense:1.01,control:1.04},
 {name:"Dorival Júnior",style:"Equilíbrio tático",attack:1.04,defense:1.03,control:1.05},
 {name:"Renato Gaúcho",style:"Liberdade ofensiva",attack:1.09,defense:.95,control:1.00},
 {name:"Abel Braga",style:"Organização e experiência",attack:1.00,defense:1.08,control:1.03}
];
const TACTICS = {
 equilibrado:{label:"Equilibrado",attack:1,defense:1},
 ofensivo:{label:"Ofensivo",attack:1.09,defense:.94},
 defensivo:{label:"Defensivo",attack:.94,defense:1.10},
 contra:{label:"Contra-ataque",attack:1.07,defense:1.04},
 posse:{label:"Posse de bola",attack:1.04,defense:1.02}
};
const FORMATIONS=["4-4-2"];
const avg=xs=>xs.length?xs.reduce((n,p)=>n+Number(p.rating||75),0)/xs.length:75;
const teamName=t=>t?.participant?.display_name||"Equipe";
function getSeriesSummary(series,participants){
 if(!series)return null;
 const ids=Array.isArray(series.participants)?series.participants:[];
 const left=participants?.find(p=>p.id===ids[0])||participants?.[0];
 const right=participants?.find(p=>p.id===ids[1])||participants?.[1];
 const wins=series.wins||{};
 const leftWins=Number(wins[ids[0]||left?.id]||0),rightWins=Number(wins[ids[1]||right?.id]||0);
 if(series.active)return `Melhor de três em andamento: ${left?.display_name||"Equipe 1"} ${leftWins} × ${rightWins} ${right?.display_name||"Equipe 2"}`;
 if(leftWins===rightWins)return `Série encerrada empatada: ${leftWins} × ${rightWins}`;
 const champion=leftWins>rightWins?left:right;
 return `Campeão da série: ${champion?.display_name||"Equipe"} (${Math.max(leftWins,rightWins)} × ${Math.min(leftWins,rightWins)})`;
}


// Composição principal obrigatória (18 jogadores).
// Os cinco jogadores restantes completam o elenco até 23, sem quota posicional fixa.
const STARTER_SQUAD_QUOTAS = {
 Goleiro:2,
 "Lateral-direito":2,
 Zagueiro:4,
 "Lateral-esquerdo":2,
 Volante:2,
 "Meio-campo":3,
 Atacante:3
};
const STARTER_NEEDS = [
 ["Goleiro",1],
 ["Lateral-direito",1],
 ["Zagueiro",2],
 ["Lateral-esquerdo",1],
 ["Volante",2],
 ["Meio-campo",2],
 ["Atacante",2]
];

function hasValidSquadComposition(teamRoster){
 // A partida é liberada com 23 atletas ativos e as 18 vagas posicionais
 // obrigatórias. As cinco vagas restantes são flexíveis: não exigem goleiro
 // reserva adicional nem qualquer outra posição específica.
 const activePlayers=teamRoster.filter(p=>(p.roster_status||"active")==="active");
 if(activePlayers.length!==23)return false;
 return Object.entries(STARTER_SQUAD_QUOTAS).every(([position,total])=>
  activePlayers.filter(p=>p.position===position).length>=total
 );
}

function hasValidStartingXi(starters){
 if(!Array.isArray(starters)||starters.length!==11)return false;
 const ids=starters.map(p=>p?.id).filter(Boolean);
 if(ids.length!==11||new Set(ids).size!==11)return false;
 const required={"Goleiro":1,"Lateral-direito":1,"Zagueiro":2,"Lateral-esquerdo":1,"Volante":2,"Meio-campo":2,"Atacante":2};
 return Object.entries(required).every(([position,count])=>
  starters.filter(p=>p.position===position).length>=count
 );
}
function sortMatchEvents(events=[]){
 return events.map((event,index)=>({event,index}))
  .sort((a,b)=>Number(a.event.minute||0)-Number(b.event.minute||0)||a.index-b.index)
  .map(item=>item.event);
}
function sortMatchHistory(matches=[]){
 return matches.map((match,index)=>({match,index}))
  .sort((a,b)=>new Date(b.match.played_at||0)-new Date(a.match.played_at||0)||b.index-a.index)
  .map(item=>item.match);
}
function getSubstitutionEvents(teams={}){
 return Object.values(teams).flatMap(team=>(team.subLog||[]).map((event,index)=>({
  ...event,participantName:team.participant?.display_name||"Participante",order:index
 }))).sort((a,b)=>Number(a.minute||0)-Number(b.minute||0)||a.participantName.localeCompare(b.participantName)||a.order-b.order);
}
function makeLineup(teamRoster){
 const activeRoster=teamRoster.filter(p=>(p.roster_status||"active")==="active");
 const used=new Set(),starters=[];
 STARTER_NEEDS.forEach(([position,count])=>
  activeRoster
   .filter(p=>p.position===position&&!used.has(p.id))
   .sort((a,b)=>Number(b.rating||75)-Number(a.rating||75))
   .slice(0,count)
   .forEach(p=>{used.add(p.id);starters.push({...p,fatigue:0});})
 );
 const remaining=activeRoster.filter(p=>!used.has(p.id));
 // Os 23 atletas são distribuídos entre 11 titulares e 12 opções de banco.
 // O elenco mantém 18 vagas posicionais obrigatórias + cinco vagas flexíveis.
 const bench=remaining
  .sort((a,b)=>Number(b.rating||75)-Number(a.rating||75))
  .map(p=>({...p,fatigue:0}));
 return {starters,bench};
}
function newTeam(participant,teamRoster){
 return {participant,...makeLineup(teamRoster),coach:COACHES[Math.floor(Math.random()*COACHES.length)],tactic:"equilibrado",formation:"4-4-2",substitutions:0,subWindows:0,lastSubMinute:null,subLog:[]};
}
export default function MatchCenter({supabase,roomId,participant,participants,roster,isHost,setMessage}){
 const [roomMatch,setRoomMatch]=useState({match_state:null,match_history:[],match_series:null,match_result:null});
 const [busy,setBusy]=useState(false),[outgoing,setOutgoing]=useState(null),[subOut,setSubOut]=useState(""),[subIn,setSubIn]=useState("");
 const current=roomMatch.match_state,score=current?.score||{},history=roomMatch.match_history||[];
 const series=roomMatch.match_series||current?.series||null,seriesActive=!!series?.active;
 const myTeam=current?.teams?.[participant?.id],editableTeam=outgoing||myTeam;
 const readyMap=current?.ready||{},myReady=!!readyMap[participant?.id],otherReady=!!readyMap[participants.find(p=>p.id!==participant?.id)?.id];
 const ready=participants.length===2&&participants.every(p=>hasValidSquadComposition(roster.filter(r=>r.participant_id===p.id)));
 const lineupPreviews=participants.map(p=>({participant:p,...makeLineup(roster.filter(r=>r.participant_id===p.id))}));

 async function load(){
  const {data,error}=await supabase.from("rooms").select("match_state,match_history,match_series,match_result").eq("id",roomId).single();
  if(error){setMessage(error.message);return;}
  setRoomMatch({match_state:data.match_state,match_history:data.match_history||[],match_series:data.match_series,match_result:data.match_result});
 }
 useEffect(()=>{load();const channel=supabase.channel("match-engine-"+roomId).on("postgres_changes",{event:"UPDATE",schema:"public",table:"rooms",filter:"id=eq."+roomId},load).subscribe();return()=>{supabase.removeChannel(channel);};},[roomId]);
 async function callRpc(fn,args,success){
  setBusy(true);setMessage("");
  const {data,error}=await supabase.rpc(fn,args);setBusy(false);
  if(error){setMessage(error.message);return null;}
  if(success)success(data);await load();return data;
 }
 async function startMatch(bestOfThree=false){
  if(!isHost)return setMessage("Somente o organizador pode iniciar o confronto.");
  if(!ready)return setMessage("Os dois elencos precisam estar completos.");
  if(current&&current.status!=="finished")return setMessage("Já existe uma partida em andamento.");
  const teams={};participants.forEach(p=>{teams[p.id]=newTeam(p,roster.filter(r=>r.participant_id===p.id));});
  const initial={match_id:crypto.randomUUID(),status:"live",minute:0,paused:true,teams,score:Object.fromEntries(participants.map(p=>[p.id,0])),events:[],result:null};
  await callRpc("start_room_match",{p_room_id:roomId,p_state:initial,p_best_of_three:bestOfThree},()=>setOutgoing(null));
 }
 function changeMyTeam(patch){if(myTeam)setOutgoing({...editableTeam,...patch});}
 async function saveTeam(){
  if(!editableTeam||!current?.paused||current?.status!=="live")return;
  if(!hasValidStartingXi(editableTeam.starters)){
   return setMessage("A escalação deve manter 11 titulares no 4-4-2: 1 goleiro, 1 lateral-direito, 2 zagueiros, 1 lateral-esquerdo, 2 volantes, 2 meio-campistas e 2 atacantes.");
  }
  if(!Array.isArray(editableTeam.bench)||editableTeam.bench.length!==12){
   return setMessage("O banco deve conter exatamente 12 jogadores.");
  }
  const allIds=[...editableTeam.starters,...editableTeam.bench].map(p=>p?.id).filter(Boolean);
  if(allIds.length!==23||new Set(allIds).size!==23){
   return setMessage("A equipe deve manter os 23 jogadores do elenco, sem duplicidade.");
  }
  await callRpc("update_room_match_team",{p_team_id:participant.id,p_team:editableTeam},()=>setOutgoing(null));
 }
 function makeSub(){
  if(!editableTeam)return;
  const out=editableTeam.starters.find(p=>p.id===subOut),incoming=editableTeam.bench.find(p=>p.id===subIn);
  if(!out||!incoming)return setMessage("Selecione quem sai e quem entra.");
  const substitutionLog=editableTeam.subLog||[];
  if(substitutionLog.some(s=>s.out_id===incoming.id||s.in_id===incoming.id))return setMessage("Este jogador já participou de uma substituição e não pode voltar à partida.");
  const newWindows=editableTeam.lastSubMinute===current.minute||current.minute===45?editableTeam.subWindows:editableTeam.subWindows+1;
  if(editableTeam.substitutions>=5)return setMessage("Limite de cinco substituições atingido.");
  if(current.minute!==45&&newWindows>3)return setMessage("Você já utilizou as três oportunidades de substituição.");
  const starters=editableTeam.starters.map(p=>p.id===out.id?{...incoming,fatigue:0}:p);
  if(!hasValidStartingXi(starters)){
   return setMessage("Essa substituição deixaria a escalação fora dos requisitos posicionais obrigatórios.");
  }
  const bench=editableTeam.bench.map(p=>p.id===incoming.id?{...out}:p);
  const subLog=[...(editableTeam.subLog||[]),{minute:current.minute,out:out.player_name,in:incoming.player_name,out_id:out.id,in_id:incoming.id}];
  changeMyTeam({...editableTeam,starters,bench,substitutions:editableTeam.substitutions+1,subWindows:newWindows,lastSubMinute:current.minute,subLog});
  setSubOut("");setSubIn("");
 }
 async function toggleReady(){await callRpc('set_room_match_ready',{p_room_id:roomId,p_ready:!myReady});}
 async function advance(){
  if(!isHost||!current?.paused||current.status!=="live")return;
  await callRpc("advance_room_match",{p_room_id:roomId,p_state:{minute:current.minute+15}});
 }

 if(!ready)return <article className="panel draw-panel"><p className="eyebrow">NOVA ETAPA • CAMPO</p><h3>Central de partidas</h3><p>Complete os dois elencos com 23 jogadores para liberar o campo.</p></article>;
 return <article className="panel draw-panel match-center">
  <p className="eyebrow">NOVA ETAPA • CAMPO</p><h3>Central de partidas</h3>
  <p>Partida de 90 minutos, avanço manual em blocos de 15 minutos, ajustes táticos nas pausas e resultado sincronizado.</p>
  {(!current||current.status==="finished")?<div className="match-launch">
   <div className="lineup-preview-grid">{lineupPreviews.map(team=><section className="panel lineup-preview" key={team.participant.id}><p className="eyebrow">PRÉVIA DA ESCALAÇÃO • {team.participant.display_name}</p><b>11 titulares automáticos</b>{team.starters.map((p,i)=><div className="bid-row" key={p.id}><span>{String(i+1).padStart(2,"0")} • {p.player_name}<small>{p.position}</small></span><b>{p.rating||75}</b></div>)}<b>Banco • {team.bench.length} jogadores</b>{team.bench.map((p,i)=><div className="bid-row" key={p.id}><span>{String(i+1).padStart(2,"0")} • {p.player_name}<small>{p.position}</small></span><b>{p.rating||75}</b></div>)}</section>)}</div>
   {isHost&&!seriesActive?<button className="primary" disabled={busy} onClick={()=>startMatch(false)}><Play size={17}/>{history.length?"Iniciar revanche":"Sortear técnicos e iniciar"}</button>:!isHost?<div className="draw-note"><Clock3 size={17}/>{seriesActive?"Aguardando o organizador iniciar o próximo jogo da série.":"Aguardando o organizador iniciar o confronto."}</div>:null}
   {isHost&&!seriesActive&&<button className="secondary" disabled={busy} onClick={()=>startMatch(true)}><Trophy size={17}/>Iniciar melhor de 3</button>}
   {current?.status==="finished"&&<div className="match-result"><p className="eyebrow">APITO FINAL</p><h2>{current.result?.home?.goals??0} × {current.result?.away?.goals??0}</h2><h3>{current.result?.winner==="Empate"?"Empate":current.result?.winner?"Vitória de "+current.result.winner:"Partida encerrada"}</h3>{Object.values(current.teams||{}).map(t=><p key={t.participant.id}>{teamName(t)} — Técnico: <b>{t.coach.name}</b></p>)}{series&&<p>{getSeriesSummary(series,participants)}</p>}{seriesActive&&isHost&&<button className="primary" disabled={busy} onClick={()=>startMatch(true)}><Trophy size={17}/>Iniciar jogo {series.game||2} da melhor de três</button>}{seriesActive&&!isHost&&<p className="draw-note">Aguardando o organizador iniciar o próximo jogo da melhor de três.</p>}</div>}
  </div>:<div className="match-live">
   <div className="match-scoreboard"><div><small>{teamName(current.teams[participants[0]?.id])}</small><strong>{score[participants[0]?.id]||0}</strong></div><div className="match-clock"><span>{current.minute}'</span><small>{current.minute===45?"INTERVALO":"PAUSA TÉCNICA"}</small></div><div><small>{teamName(current.teams[participants[1]?.id])}</small><strong>{score[participants[1]?.id]||0}</strong></div></div>
   <div className="coach-grid">{participants.map(p=>{const t=current.teams[p.id];return <div className="coach-card" key={p.id}><p className="eyebrow">{p.display_name}</p><b>{t?.coach?.name}</b><small>{t?.coach?.style}</small><small>Influência do técnico: até 15%</small></div>;})}</div>
   <div className="draw-note"><Clock3 size={17}/><span>{current.minute===45?"Intervalo: ajuste seu time para o segundo tempo.":"Pausa aos "+current.minute+" minutos. Faça suas alterações e salve antes de avançar."}</span></div>
   {editableTeam&&<div className="team-control panel">
    <p className="eyebrow">SEU COMANDO TÉCNICO</p>
    <label>Esquema tático</label><div className="draw-note"><span>4-4-2 • Formação oficial desta partida</span></div>
    <label>Estratégia</label><select value={editableTeam.tactic} onChange={e=>changeMyTeam({tactic:e.target.value})}>{Object.entries(TACTICS).map(([k,v])=><option key={k} value={k}>{v.label}</option>)}</select>
    <div className="sub-status"><b>Substituições: {editableTeam.substitutions}/5</b><span>Janelas: {editableTeam.subWindows}/3 (intervalo não conta)</span></div>
    <label>Substituição</label><div className="substitution-row">
     <select value={subOut} onChange={e=>setSubOut(e.target.value)}><option value="">Sai — titular</option>{editableTeam.starters.map(p=><option key={p.id} value={p.id}>{p.player_name} ({p.position})</option>)}</select>
     <ArrowLeftRight size={18}/>
     <select value={subIn} onChange={e=>setSubIn(e.target.value)}><option value="">Entra — reserva</option>{editableTeam.bench.map(p=><option key={p.id} value={p.id}>{p.player_name} ({p.position})</option>)}</select>
     <button className="secondary" disabled={busy||editableTeam.substitutions>=5||!subOut||!subIn} onClick={makeSub}>Adicionar</button>
    </div>
    <div className="lineup-mini"><b>Time titular</b>{editableTeam.starters.map(p=><div className="bid-row" key={p.id}><span>{p.player_name}<small>{p.position}</small></span><b>{p.rating||75}</b></div>)}</div>
    <button className="primary" disabled={busy||!outgoing} onClick={saveTeam}>Salvar alterações do meu time</button>
    <small>As mudanças ficam privadas até serem salvas e passam a valer no próximo bloco.</small>
   </div>}
   <div className="match-events"><b>Eventos da partida</b>{current.events?.length?sortMatchEvents(current.events).map((e,i)=><div className="bid-row" key={`${e.participant_id||e.team}-${e.minute}-${i}`}><span>{e.minute}' • {e.player}<small>{e.team}</small></span><b>GOL</b></div>):<small>Nenhum gol até aqui.</small>}</div>
   <div className="match-events"><b>Substituições realizadas</b>{getSubstitutionEvents(current.teams).length?getSubstitutionEvents(current.teams).map((s,i)=><div className="bid-row" key={`${s.participantName}-${s.minute}-${i}`}><span>{s.minute}' • {s.in}<small>{s.participantName} • sai {s.out}</small></span><b>SUB</b></div>):<small>Nenhuma substituição realizada.</small>}</div>
   <div className="match-ready-row"><div className="draw-note"><Clock3 size={17}/><span>Você: <b>{myReady?'PRONTO':'aguardando'}</b> • Adversário: <b>{otherReady?'PRONTO':'aguardando'}</b></span></div><button className={myReady?'secondary':'primary'} disabled={busy||!!outgoing} onClick={toggleReady}>{myReady?'Cancelar PRONTO':'Estou PRONTO'}</button></div>
   {isHost?<button className="primary" disabled={busy||!!outgoing||!myReady||!otherReady} onClick={advance}><Play size={17}/>Avançar para {current.minute+15}'</button>:<div className="draw-note"><Clock3 size={17}/>Aguardando o organizador avançar depois que os dois confirmarem PRONTO.</div>}
  </div>}
  {history.length>0&&<div className="match-history"><p className="eyebrow">HISTÓRICO DO CONFRONTO</p>{sortMatchHistory(history).map((h,i)=><div className="bid-row" key={h.match_id||i}><span>Partida • {new Date(h.played_at||0).toLocaleDateString("pt-BR")}</span><b>{h.home?.goals} × {h.away?.goals}</b></div>)}</div>}
 </article>;
}
