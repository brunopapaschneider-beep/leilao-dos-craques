import React, { useCallback, useEffect, useState } from "react";
import { Trophy, CalendarDays, RefreshCw, ShieldCheck } from "lucide-react";

const statusLabel = {
  draft: "Rascunho", registration: "Inscrições", scheduled: "Calendário gerado",
  in_progress: "Em andamento", finished: "Encerrado", cancelled: "Cancelado",
  pending: "Pendente", ready: "Pronto", live: "Ao vivo"
};

export default function ChampionshipCenter({ supabase, roomId, participant, participants, isHost, setMessage }) {
  const [championship, setChampionship] = useState(null);
  const [entries, setEntries] = useState([]);
  const [rounds, setRounds] = useState([]);
  const [fixtures, setFixtures] = useState([]);
  const [standings, setStandings] = useState([]);
  const [name, setName] = useState("Campeonato Leilão dos Craques");
  const [busy, setBusy] = useState(false);
  const [loading, setLoading] = useState(true);

  const load = useCallback(async () => {
    if (!roomId) return;
    const { data: champ, error } = await supabase.from("championships")
      .select("id,room_id,name,status,created_at").eq("room_id", roomId).maybeSingle();
    if (error) { setMessage(error.message); setLoading(false); return; }
    setChampionship(champ || null);
    if (!champ) {
      setEntries([]); setRounds([]); setFixtures([]); setStandings([]);
      setLoading(false); return;
    }
    const [e, r, f, st] = await Promise.all([
      supabase.from("championship_entries").select("id,participant_id,display_name_snapshot,club_name_snapshot,status,seed").eq("championship_id", champ.id).order("seed"),
      supabase.from("championship_rounds").select("id,round_number,status").eq("championship_id", champ.id).order("round_number"),
      supabase.from("championship_fixtures").select("id,round_id,home_entry_id,away_entry_id,status,home_score,away_score,started_at,finished_at").eq("championship_id", champ.id).order("created_at"),
      supabase.from("championship_standings").select("*").eq("championship_id", champ.id).order("position")
    ]);
    const err = e.error || r.error || f.error || st.error;
    if (err) setMessage(err.message);
    setEntries(e.data || []); setRounds(r.data || []); setFixtures(f.data || []); setStandings(st.data || []);
    setLoading(false);
  }, [supabase, roomId, setMessage]);

  useEffect(() => {
    load();
    const channel = supabase.channel("championship-center-" + roomId)
      .on("postgres_changes", { event: "*", schema: "public", table: "championships", filter: "room_id=eq." + roomId }, load)
      .on("postgres_changes", { event: "*", schema: "public", table: "championship_entries" }, load)
      .on("postgres_changes", { event: "*", schema: "public", table: "championship_rounds" }, load)
      .on("postgres_changes", { event: "*", schema: "public", table: "championship_fixtures" }, load)
      .subscribe();
    return () => { supabase.removeChannel(channel); };
  }, [load, supabase, roomId]);

  async function runRpc(fn, args, successText) {
    setBusy(true); setMessage("");
    const { data, error } = await supabase.rpc(fn, args);
    setBusy(false);
    if (error) { setMessage(error.message); return; }
    setMessage(successText);
    await load();
    return data;
  }

  const canManage = !!isHost;
  const entryById = Object.fromEntries(entries.map(e => [e.id, e]));
  const roundById = Object.fromEntries(rounds.map(r => [r.id, r]));
  const myEntry = entries.find(e => e.participant_id === participant?.id);

  return <section className="panel championship-panel">
    <div className="championship-heading">
      <div><p className="eyebrow">COMPETIÇÃO MULTIPLAYER</p><h2><Trophy size={21}/> Campeonato</h2></div>
      <button className="secondary" onClick={load} disabled={loading || busy} title="Atualizar"><RefreshCw size={15}/> Atualizar</button>
    </div>
    {loading ? <p className="muted">Carregando campeonato...</p> : !championship ? <>
      <p className="muted">Esta sala ainda não possui campeonato cadastrado. O campeonato reúne os participantes e cria uma tabela de confrontos sem alterar os elencos.</p>
      {canManage ? <div className="championship-create">
        <label htmlFor="championship-name">Nome da competição</label>
        <input id="championship-name" value={name} maxLength={80} onChange={e => setName(e.target.value)} />
        <button className="primary" disabled={busy || name.trim().length < 2} onClick={() => runRpc("create_championship", { p_room_id: roomId, p_name: name.trim() }, "Campeonato criado. Próximo passo: inscrever as equipes.")}>Criar campeonato</button>
      </div> : <p className="notice small"><ShieldCheck size={15}/> Aguardando o organizador criar o campeonato.</p>}
    </> : <>
      <div className="championship-summary">
        <div><small>Competição</small><b>{championship.name}</b></div>
        <span className="pill">{statusLabel[championship.status] || championship.status}</span>
        <div><small>Equipes inscritas</small><b>{entries.length}</b></div>
        <div><small>Rodadas</small><b>{rounds.length}</b></div>
        <div><small>Confrontos</small><b>{fixtures.length}</b></div>
      </div>
      {canManage && championship.status === "registration" && <>
        <div className="championship-actions">
          <button className="secondary" disabled={busy || participants.length < 2} onClick={() => runRpc("register_championship_entries", { p_championship_id: championship.id }, "Equipes da sala inscritas no campeonato.")}>Inscrever participantes da sala</button>
          <button className="primary" disabled={busy || entries.length < 2} onClick={() => runRpc("generate_championship_schedule", { p_championship_id: championship.id }, "Calendário gerado. Confira as rodadas e a classificação.")}>Gerar calendário</button>
        </div>
        <p className="pitch-footnote">A inscrição inclui os participantes já cadastrados nesta sala. A geração do calendário é única e não duplica confrontos.</p>
      </>}
      {championship.status === "registration" && !canManage && <p className="notice small">Aguardando o organizador inscrever as equipes e gerar o calendário.</p>}
      {myEntry && <p className="muted small">Sua equipe: <b>{myEntry.club_name_snapshot || myEntry.display_name_snapshot}</b></p>}
      <div className="championship-section">
        <h3>Classificação</h3>
        {standings.length ? <div className="championship-table-wrap"><table className="championship-table">
          <thead><tr><th>#</th><th>Equipe</th><th>J</th><th>V</th><th>E</th><th>D</th><th>GP</th><th>GC</th><th>SG</th><th>PTS</th></tr></thead>
          <tbody>{standings.map(row => <tr key={row.entry_id}><td>{row.position}</td><td>{row.club_name_snapshot || row.display_name_snapshot}</td><td>{row.played}</td><td>{row.wins}</td><td>{row.draws}</td><td>{row.losses}</td><td>{row.goals_for}</td><td>{row.goals_against}</td><td>{row.goal_difference}</td><td><b>{row.points}</b></td></tr>)}</tbody>
        </table></div> : <p className="muted">A classificação aparecerá quando houver resultados oficiais.</p>}
      </div>
      <div className="championship-section">
        <h3><CalendarDays size={17}/> Calendário</h3>
        {!rounds.length ? <p className="muted">O calendário ainda não foi gerado.</p> : rounds.map(round => <div className="championship-round" key={round.id}>
          <h4>Rodada {round.round_number} <span>{statusLabel[round.status] || round.status}</span></h4>
          {fixtures.filter(f => f.round_id === round.id).map(fixture => {
            const home = entryById[fixture.home_entry_id], away = entryById[fixture.away_entry_id];
            return <div className="championship-fixture" key={fixture.id}>
              <span>{home?.club_name_snapshot || home?.display_name_snapshot || "Equipe"}</span>
              <b>{fixture.status === "finished" ? `${fixture.home_score} × ${fixture.away_score}` : "×"}</b>
              <span>{away?.club_name_snapshot || away?.display_name_snapshot || "Equipe"}</span>
              <small>{statusLabel[fixture.status] || fixture.status}</small>
            </div>;
          })}
        </div>)}
      </div>
      <p className="pitch-footnote">Nesta etapa, o painel exibe inscrições, calendário e classificação. A abertura e o controle das partidas pelo motor isolado serão conectados na próxima etapa.</p>
    </>}
  </section>;
}
