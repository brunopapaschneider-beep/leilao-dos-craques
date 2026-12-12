import React, { useCallback, useEffect, useMemo, useState } from "react";
import { Trophy, CalendarDays, RefreshCw, ShieldCheck, Copy, Plus, KeyRound, Play } from "lucide-react";
import ChampionshipFixtureMatchCenter from "./ChampionshipFixtureMatchCenter.jsx";

const labels={registration:"Inscrições abertas",scheduled:"Calendário gerado",in_progress:"Em andamento",finished:"Encerrado",cancelled:"Cancelado",pending:"Pendente",ready:"Próximo jogo",live:"Ao vivo",completed:"Concluída"};

export default function ChampionshipPortal({supabase,participant,setMessage}){
 const [championships,setChampionships]=useState([]);
 const [selectedId,setSelectedId]=useState("");
 const [championship,setChampionship]=useState(null);
 const [entries,setEntries]=useState([]);
 const [rounds,setRounds]=useState([]);
 const [fixtures,setFixtures]=useState([]);
 const [byes,setByes]=useState([]);
 const [standings,setStandings]=useState([]);
 const [name,setName]=useState("Campeonato Leilão dos Craques");
 const [inviteCode,setInviteCode]=useState("");
 const [createdCode,setCreatedCode]=useState("");
 const [busy,setBusy]=useState(false);
 const [loading,setLoading]=useState(true);
 const [openFixtureId,setOpenFixtureId]=useState("");
 const [authUserId,setAuthUserId]=useState("");
 useEffect(()=>{supabase.auth.getUser().then(({data})=>setAuthUserId(data.user?.id||""));},[supabase]);

 const loadList=useCallback(async()=>{
  const {data,error}=await supabase.from("championships_v2")
   .select("id,name,status,invite_code,created_by,created_at").order("created_at",{ascending:false});
  if(error){setMessage(error.message);setLoading(false);return;}
  const rows=data||[];setChampionships(rows);
  if(!selectedId&&rows.length)setSelectedId(rows[0].id);
  if(selectedId&&!rows.some(x=>x.id===selectedId))setSelectedId(rows[0]?.id||"");
  setLoading(false);
 },[supabase,setMessage,selectedId]);

 const loadDetails=useCallback(async()=>{
  if(!selectedId){setChampionship(null);setEntries([]);setRounds([]);setFixtures([]);setByes([]);setStandings([]);return;}
  const {data:champ,error:champError}=await supabase.from("championships_v2")
   .select("id,name,status,invite_code,created_by,created_at").eq("id",selectedId).single();
  if(champError){setMessage(champError.message);return;}
  const [e,r,f,b,s]=await Promise.all([
   supabase.from("championship_entries_v2").select("id,participant_id,display_name_snapshot,club_name_snapshot,status,seed").eq("championship_id",selectedId).order("created_at"),
   supabase.from("championship_rounds_v2").select("id,round_number,status").eq("championship_id",selectedId).order("round_number"),
   supabase.from("championship_fixtures_v2").select("id,round_id,home_entry_id,away_entry_id,status,home_score,away_score,started_at,finished_at,match_series").eq("championship_id",selectedId).order("created_at"),
   supabase.from("championship_byes_v2").select("id,round_id,entry_id,awarded_points").eq("championship_id",selectedId).order("created_at"),
   supabase.from("championship_standings_v2").select("*").eq("championship_id",selectedId).order("position")
  ]);
  const err=e.error||r.error||f.error||b.error||s.error;if(err){setMessage(err.message);return;}
  setChampionship(champ);setEntries(e.data||[]);setRounds(r.data||[]);setFixtures(f.data||[]);setByes(b.data||[]);setStandings(s.data||[]);
 },[supabase,selectedId,setMessage]);

 useEffect(()=>{loadList();},[loadList]);
 useEffect(()=>{loadDetails();},[loadDetails]);
 useEffect(()=>{
  if(!selectedId)return;
  const channel=supabase.channel("championship-portal-"+selectedId)
   .on("postgres_changes",{event:"*",schema:"public",table:"championship_fixtures_v2",filter:"championship_id=eq."+selectedId},()=>{loadDetails();})
   .subscribe();
  return()=>{supabase.removeChannel(channel);};
 },[supabase,selectedId,loadDetails]);
 const isOrganizer=!!authUserId&&championship?.created_by===authUserId;
 const entryById=useMemo(()=>Object.fromEntries(entries.map(e=>[e.id,e])),[entries]);
 const myEntry=entries.find(e=>e.participant_id===participant?.id);

 async function action(fn,args,success){
  setBusy(true);setMessage("");
  const {data,error}=await supabase.rpc(fn,args);
  setBusy(false);
  if(error){setMessage(error.message);return null;}
  if(success)setMessage(success);
  await loadList();
  if(selectedId)await loadDetails();
  return data;
 }
 async function create(){
  const data=await action("create_championship_v2",{p_name:name.trim()},"Campeonato criado. Compartilhe o código para receber os clubes.");
  if(data?.championship_id){setSelectedId(data.championship_id);setCreatedCode(data.invite_code);}
 }
 async function join(){
  if(!participant?.id)return setMessage("Entre em uma sala e selecione seu clube antes de se inscrever.");
  const data=await action("join_championship_v2",{p_invite_code:inviteCode.trim().toUpperCase(),p_participant_id:participant.id},"Seu clube foi inscrito no campeonato.");
  if(data?.championship_id){setSelectedId(data.championship_id);setInviteCode("");}
 }
 async function generate(){
  await action("generate_championship_schedule_v2",{p_championship_id:selectedId},"Calendário gerado.");
  await loadDetails();
 }
 async function refresh(){setLoading(true);await loadList();await loadDetails();setLoading(false);}

 if(openFixtureId)return <ChampionshipFixtureMatchCenter supabase={supabase} fixtureId={openFixtureId} participant={participant} isOrganizer={isOrganizer} setMessage={setMessage} onClose={()=>setOpenFixtureId("")} onChanged={async()=>{await loadDetails();}} />;
 return <section className="panel championship-panel">
  <div className="championship-heading">
   <div><p className="eyebrow">LIGA MULTIPLAYER • CLUBES DE SALAS DIFERENTES</p><h2><Trophy size={21}/> Central de Campeonatos</h2></div>
   <button className="secondary" onClick={refresh} disabled={loading||busy} title="Atualizar"><RefreshCw size={15}/> Atualizar</button>
  </div>
  <div className="championship-create">
   <h3>Criar competição</h3>
   <label>Nome do campeonato</label>
   <input value={name} maxLength={80} onChange={e=>setName(e.target.value)} />
   <button className="primary" disabled={busy||name.trim().length<2} onClick={create}><Plus size={16}/> Criar campeonato</button>
  </div>
  <div className="championship-create">
   <h3>Entrar em uma competição</h3>
   <label>Código de convite</label>
   <input value={inviteCode} maxLength={8} onChange={e=>setInviteCode(e.target.value.toUpperCase())} placeholder="8 caracteres"/>
   <button className="secondary" disabled={busy||inviteCode.trim().length!==8||!participant?.id} onClick={join}><KeyRound size={16}/> Inscrever meu clube</button>
   <small>Será inscrito o clube vinculado à sua participação nesta sala. O elenco permanece na sala original.</small>
  </div>
  {createdCode&&<div className="notice small"><b>Código do campeonato: {createdCode}</b><button className="secondary" onClick={()=>{navigator.clipboard?.writeText(createdCode);setMessage("Código copiado.");}}><Copy size={14}/> Copiar</button></div>}
  <div className="championship-create">
   <label>Meus campeonatos</label>
   <select value={selectedId} onChange={e=>setSelectedId(e.target.value)}>
    <option value="">Selecione um campeonato</option>
    {championships.map(c=><option key={c.id} value={c.id}>{c.name} • {labels[c.status]||c.status}</option>)}
   </select>
  </div>
  {loading?<p className="muted">Carregando...</p>:!championship?<p className="muted">Crie um campeonato ou entre usando um código de convite.</p>:<>
   <div className="championship-summary">
    <div><small>Competição</small><b>{championship.name}</b></div>
    <span className="pill">{labels[championship.status]||championship.status}</span>
    <div><small>Equipes</small><b>{entries.length}</b></div>
    <div><small>Rodadas</small><b>{rounds.length}</b></div>
    <div><small>Confrontos</small><b>{fixtures.length}</b></div>
    <div><small>Folgas</small><b>{byes.length}</b></div>
   </div>
   {myEntry?<p className="muted small">Seu clube: <b>{myEntry.club_name_snapshot||myEntry.display_name_snapshot}</b></p>:<p className="notice small"><ShieldCheck size={15}/> Seu clube ainda não está inscrito nesta competição.</p>}
   {isOrganizer&&championship.status==="registration"&&<div className="championship-actions">
    <button className="primary" disabled={busy||entries.length<2} onClick={generate}>Gerar calendário de turno único</button>
   </div>}
   <div className="championship-section">
    <h3>Classificação</h3>
    {standings.length?<div className="championship-table-wrap"><table className="championship-table">
     <thead><tr><th>#</th><th>Clube</th><th>J</th><th>V</th><th>E</th><th>D</th><th>GP</th><th>GC</th><th>SG</th><th>V. Adm.</th><th>PTS</th></tr></thead>
     <tbody>{standings.map(row=><tr key={row.entry_id}><td>{row.position}</td><td>{row.club_name_snapshot||row.display_name_snapshot}</td><td>{row.played}</td><td>{row.wins}</td><td>{row.draws}</td><td>{row.losses}</td><td>{row.goals_for}</td><td>{row.goals_against}</td><td>{row.goal_difference}</td><td>{row.administrative_wins||0}</td><td><b>{row.points}</b></td></tr>)}</tbody>
    </table></div>:<p className="muted">A classificação será atualizada após os resultados oficiais.</p>}
   </div>
   <div className="championship-section">
    <h3><CalendarDays size={17}/> Calendário</h3>
    {!rounds.length?<p className="muted">Aguardando geração do calendário.</p>:rounds.map(round=><div className="championship-round" key={round.id}>
     <h4>Rodada {round.round_number} <span>{labels[round.status]||round.status}</span></h4>
     {fixtures.filter(f=>f.round_id===round.id).map(f=>{
      const home=entryById[f.home_entry_id],away=entryById[f.away_entry_id];
      return <div className="championship-fixture" key={f.id}>
       <span>{home?.club_name_snapshot||home?.display_name_snapshot||"Clube"}</span>
       <b>{f.status==="finished"?`${f.home_score} × ${f.away_score}`:"×"}</b>
       <span>{away?.club_name_snapshot||away?.display_name_snapshot||"Clube"}</span>
       <small>{labels[f.status]||f.status}</small>
       <button className="secondary" onClick={()=>setOpenFixtureId(f.id)} disabled={!isOrganizer&&![f.home_entry_id,f.away_entry_id].includes(myEntry?.id)}><Play size={14}/> Abrir confronto</button>
      </div>;
     })}
     {byes.filter(bye=>bye.round_id===round.id).map(bye=>{
      const team=entryById[bye.entry_id];
      return <div className="notice small" key={bye.id}><b>Folga:</b> {team?.club_name_snapshot||team?.display_name_snapshot||"Clube"} • vitória administrativa (+{bye.awarded_points} pontos)</div>;
     })}
    </div>)}
   </div>
   <p className="pitch-footnote">As partidas do campeonato usam estado próprio por confronto, sem alterar o campo da sala de leilão.</p>
  </>}
 </section>;
}
