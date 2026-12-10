import React, { useEffect, useMemo, useRef, useState } from "react";
import { createClient } from "@supabase/supabase-js";
import { Gavel, Users, Wallet, ShieldCheck, Plus, Minus, Radio, Trophy, LogOut, Activity, Clock3, TrendingUp, Shuffle } from "lucide-react";
import MatchCenter from "./MatchCenter.jsx";
import ChampionshipPortal from "./ChampionshipPortal.jsx";
import RosterMarket from "./RosterMarket.jsx";

const url = import.meta.env.VITE_SUPABASE_URL;
const anon = import.meta.env.VITE_SUPABASE_ANON_KEY;
const supabase = url && anon ? createClient(url, anon) : null;

const money = (n) => new Intl.NumberFormat("pt-BR", {style:"currency", currency:"BRL"}).format(Number(n || 0));
const errText = (e) => e?.message || "Não foi possível concluir a operação.";

const CLUBS = [
{name:"Seleção Brasileira",wiki:"Seleção Brasileira de Futebol",group:"Seleção"},
{name:"Flamengo",wiki:"Clube de Regatas do Flamengo",group:"Série A"},
{name:"Palmeiras",wiki:"Sociedade Esportiva Palmeiras",group:"Série A"},
{name:"Corinthians",wiki:"Sport Club Corinthians Paulista",group:"Série A"},
{name:"São Paulo",wiki:"São Paulo Futebol Clube",group:"Série A"},
{name:"Santos",wiki:"Santos Futebol Clube",group:"Série A"},
{name:"Grêmio",wiki:"Grêmio Foot-Ball Porto Alegrense",group:"Série A"},
{name:"Internacional",wiki:"Sport Club Internacional",group:"Série A"},
{name:"Atlético-MG",wiki:"Clube Atlético Mineiro",group:"Série A"},
{name:"Cruzeiro",wiki:"Cruzeiro Esporte Clube",group:"Série A"},
{name:"Botafogo",wiki:"Botafogo de Futebol e Regatas",group:"Série A"},
{name:"Fluminense",wiki:"Fluminense Football Club",group:"Série A"},
{name:"Vasco",wiki:"Club de Regatas Vasco da Gama",group:"Série A"},
{name:"Bahia",wiki:"Esporte Clube Bahia",group:"Série A"},
{name:"Vitória",wiki:"Esporte Clube Vitória",group:"Série A"},
{name:"Athletico-PR",wiki:"Club Athletico Paranaense",group:"Série A/B"},
{name:"Fortaleza",wiki:"Fortaleza Esporte Clube",group:"Série A/B"},
{name:"Ceará",wiki:"Ceará Sporting Club",group:"Série A/B"},
{name:"Sport",wiki:"Sport Club do Recife",group:"Série A/B"},
{name:"Coritiba",wiki:"Coritiba Foot Ball Club",group:"Série A/B"},
{name:"Goiás",wiki:"Goiás Esporte Clube",group:"Tradicional"},
{name:"América-MG",wiki:"América Futebol Clube (Belo Horizonte)",group:"Tradicional"},
{name:"Chapecoense",wiki:"Associação Chapecoense de Futebol",group:"Tradicional"},
{name:"Criciúma",wiki:"Criciúma Esporte Clube",group:"Tradicional"},
{name:"Ponte Preta",wiki:"Associação Atlética Ponte Preta",group:"Tradicional"},
{name:"Guarani",wiki:"Guarani Futebol Clube",group:"Tradicional"},
{name:"Santa Cruz",wiki:"Santa Cruz Futebol Clube",group:"Tradicional"},
{name:"Náutico",wiki:"Clube Náutico Capibaribe",group:"Tradicional"},
{name:"Remo",wiki:"Clube do Remo",group:"Tradicional"},
{name:"Paysandu",wiki:"Paysandu Sport Club",group:"Tradicional"},
{name:"Vila Nova",wiki:"Vila Nova Futebol Clube",group:"Tradicional"},
{name:"ABC",wiki:"ABC Futebol Clube",group:"Tradicional"},
{name:"Figueirense",wiki:"Figueirense Futebol Clube",group:"Tradicional"}
];

const SORTED_CLUBS = [...CLUBS].sort((a,b) => a.name.localeCompare(b.name, "pt-BR", { sensitivity: "base" }));

const POSITION_QUOTAS = {"Goleiro":2,"Lateral-direito":2,"Zagueiro":4,"Lateral-esquerdo":2,"Volante":2,"Meio-campo":3,"Atacante":3};
const STARTER_SQUAD_SIZE = Object.values(POSITION_QUOTAS).reduce((sum,n)=>sum+n,0);
function PlayerPortrait({player}) {
 const [failed,setFailed]=useState(false);
 useEffect(()=>{setFailed(false);},[player.image_url]);
 return player.image_url && !failed
  ? <img src={player.image_url} alt={player.player_name || ""} loading="lazy" referrerPolicy="no-referrer" onError={()=>setFailed(true)}/>
  : <span className="pitch-initial">{player.player_name?.slice(0,1)}</span>;
}

function RosterPitch({players}) {
 const groups=[{label:"ATAQUE",positions:["Atacante"]},{label:"MEIO-CAMPO",positions:["Volante","Meio-campo"]},{label:"DEFESA",positions:["Lateral-esquerdo","Zagueiro","Lateral-direito"]},{label:"GOLEIROS",positions:["Goleiro"]}];
 const short={"Lateral-direito":"LD","Lateral-esquerdo":"LE","Meio-campo":"MEI","Volante":"VOL","Atacante":"ATA","Zagueiro":"ZAG","Goleiro":"GOL"};
 return <section className="pitch-panel"><div className="pitch-heading"><div><p className="eyebrow">VISÃO TÁTICA</p><h3>Elenco por posição</h3></div><b>{players.length}/23</b></div><div className="football-pitch"><div className="pitch-line pitch-halfway"/><div className="pitch-circle"/>{groups.map(group=><div className="pitch-row" key={group.label}>{group.positions.flatMap(position=>players.filter(p=>p.position===position).sort((a,b)=>Number(b.rating||75)-Number(a.rating||75)).map(p=><div className="pitch-player" key={p.id||p.player_name}><PlayerPortrait player={p}/><small>{p.player_name}</small><em>{short[position]}</em></div>))}</div>)}</div><div className="position-progress">{Object.entries(POSITION_QUOTAS).map(([position,quota])=>{const count=players.filter(p=>p.position===position).length,done=count>=quota;return <div className="position-progress-row" key={position}><span>{position}</span><div className="position-progress-track"><i style={{width:Math.min(100,count/quota*100)+"%"}}/></div><b className={done?"complete":""}>{count}/{quota}</b></div>;})}</div><p className="pitch-footnote">As 18 vagas posicionais formam a composição principal. As cinco vagas restantes serão completadas na etapa de preenchimento final.</p></section>;
}


function ClubBadge({wiki,name,large=false}) {
 const [src,setSrc]=useState("");
 useEffect(()=>{if(!wiki){setSrc("");return;}let cancelled=false;fetch(`https://pt.wikipedia.org/api/rest_v1/page/summary/${encodeURIComponent(wiki)}`).then(r=>r.ok?r.json():Promise.reject()).then(d=>{if(!cancelled)setSrc(d?.thumbnail?.source||d?.originalimage?.source||"");}).catch(()=>{if(!cancelled)setSrc("");});return()=>{cancelled=true;};},[wiki]);
 return <span className={large?"club-badge club-badge-large":"club-badge"}>{src?<img src={src} alt={`Escudo de ${name}`}/>:<span>{name?.slice(0,2)?.toUpperCase()||"BR"}</span>}</span>;
}


const CLUB_PALETTE = {
  "Seleção Brasileira":["#F5C400","#168A45"],"Flamengo":["#C8102E","#111111"],"Palmeiras":["#087A42","#FFFFFF"],"Corinthians":["#F5F5F5","#171717"],"São Paulo":["#D71920","#171717"],"Santos":["#171717","#FFFFFF"],"Grêmio":["#1595D3","#111111"],"Internacional":["#D71920","#FFFFFF"],"Atlético-MG":["#171717","#FFFFFF"],"Cruzeiro":["#0756A5","#FFFFFF"],"Botafogo":["#171717","#FFFFFF"],"Fluminense":["#7A1732","#16834A"],"Vasco":["#171717","#FFFFFF"],"Bahia":["#0879C9","#D71920"],"Vitória":["#D71920","#171717"],"Athletico-PR":["#D71920","#171717"],"Fortaleza":["#0756A5","#D71920"],"Ceará":["#171717","#FFFFFF"],"Sport":["#D71920","#171717"],"Coritiba":["#087A42","#FFFFFF"],"Goiás":["#087A42","#FFFFFF"],"América-MG":["#087A42","#171717"],"Chapecoense":["#168A45","#FFFFFF"],"Criciúma":["#F4C400","#171717"],"Ponte Preta":["#171717","#FFFFFF"],"Guarani":["#087A42","#FFFFFF"],"Santa Cruz":["#171717","#FFFFFF"],"Náutico":["#D71920","#FFFFFF"],"Remo":["#0756A5","#FFFFFF"],"Paysandu":["#0756A5","#FFFFFF"],"Vila Nova":["#D71920","#FFFFFF"],"ABC":["#171717","#FFFFFF"],"Figueirense":["#171717","#FFFFFF"]
};
const clubColors = name => CLUB_PALETTE[name] || ["#245A80","#D6AD5C"];

export default function App() {
  const [session, setSession] = useState(null);
  const [profile, setProfile] = useState(null);
  const [room, setRoom] = useState(null);
  const [participants, setParticipants] = useState([]);
  const [lot, setLot] = useState(null);
  const [bids, setBids] = useState([]);
  const [roster, setRoster] = useState([]);
  const [name, setName] = useState("");
  const [clubName, setClubName] = useState("Seleção Brasileira");
  const [clubDraft, setClubDraft] = useState("Seleção Brasileira");
  const [roomCode, setRoomCode] = useState("");
  const [budget, setBudget] = useState("250");
  const [limit, setLimit] = useState("250");
  const [increment, setIncrement] = useState("1");
  const [manualBid, setManualBid] = useState("");
  const [playerPhoto, setPlayerPhoto] = useState("");
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState("");
  const [myPrivate, setMyPrivate] = useState(null);
  const [myProxy, setMyProxy] = useState(null);
  const [bidMode, setBidMode] = useState("automatic");
  const [bidModeTouched, setBidModeTouched] = useState(false);
  const bidModeTouchedRef = useRef(false);
  const saveLimitInFlightRef = useRef(false);

  const participant = useMemo(() => participants.find(p => p.id === profile?.participant_id), [participants, profile]);
  const isHost = participant?.is_host === true;
  const normalDrawTurnParticipantId = room?.draw_turn_participant_id || participants[0]?.id;
  const activeRoster = useMemo(() => roster.filter(r => (r.roster_status || "active") === "active"), [roster]);

  const myActiveRoster = useMemo(() => activeRoster.filter(r => r.participant_id === participant?.id), [activeRoster, participant?.id]);
  const myPositionCount = lot?.position ? myActiveRoster.filter(r => r.position === lot.position).length : 0;
  const myPositionQuota = lot?.position ? POSITION_QUOTAS[lot.position] : null;
  const positionBlockedForMe = !!lot && (lot.is_legend ? (myActiveRoster.length >= 23) : myActiveRoster.length >= STARTER_SQUAD_SIZE || myPositionQuota == null || myPositionCount >= myPositionQuota);

  const legendCounts = participants.map(p => ({
    id: p.id,
    count: activeRoster.filter(r => r.participant_id === p.id && r.is_legend).length
  }));
  // Reabre a fase de lendas também na interface quando o banco ainda está em
  // "players", mas algum participante não completou 3/3.
  const legendsPhaseActive = room?.auction_phase === "legends" ||
    (participants.length === 2 && legendCounts.some(p => p.count < 3));
  const legendsComplete = room?.auction_phase === "legends_complete";
  const playerWithLegendSlots = legendCounts.find(p => p.count < 3);
  const otherPlayerWithLegendSlots = legendCounts.filter(p => p.count < 3);
  const forcedLegendDrawerId = legendsPhaseActive && otherPlayerWithLegendSlots.length === 1
    ? otherPlayerWithLegendSlots[0].id
    : null;
  // Durante a conclusão das lendas, somente o participante com vaga pendente
  // pode configurar e enviar lances no lote de lenda, independentemente de
  // qualquer contagem de elenco temporariamente desatualizada no cliente.
  const legendBidBlocked = !!lot?.is_legend && (
    forcedLegendDrawerId
      ? participant?.id !== forcedLegendDrawerId
      : activeRoster.filter(r => r.participant_id === participant?.id && r.is_legend).length >= 3
  );
  const drawTurnParticipantId = forcedLegendDrawerId || normalDrawTurnParticipantId;
  const isMyDrawTurn = participant?.id === drawTurnParticipantId;
  const drawTurnName = participants.find(p => p.id === drawTurnParticipantId)?.display_name || "Jogador 1";
  const highest = bids.length ? bids[bids.length - 1] : null;
  const personalIncrement = Math.max(1, Math.trunc(Number(increment) || 1));
  const nextBid = lot ? (lot.current_winner ? Number(lot.current_bid) + (myProxy?.mode === "manual" ? 1 : personalIncrement) : Number(lot.starting_bid)) : 0;
  const chosenBid = manualBid === "" ? nextBid : Number(manualBid);
  const myTop = highest?.participant_id === participant?.id;
  const mySpent = Number(participant?.spent || 0);
  const myBalance = Math.max(0, Number(participant?.budget || 0) - mySpent + Number(participant?.market_credit || 0));
  const rosterCounts = useMemo(() => participants.map(p => ({...p, rosterCount: activeRoster.filter(r => r.participant_id === p.id).length, legendCount: activeRoster.filter(r => r.participant_id === p.id && r.is_legend).length, balance: Math.max(0, Number(p.budget || 0) - Number(p.spent || 0) + Number(p.market_credit || 0))})), [participants, activeRoster]);
  const myLegendCount = activeRoster.filter(r => r.participant_id === participant?.id && r.is_legend).length;
  const myLegendLimitReached = myLegendCount >= 3;
  const bothLegendLimitsReached = legendCounts.length === 2 && legendCounts.every(p => p.count >= 3);
  const effectiveAuctionPhase = room?.auction_phase || "legends";
  const auctionPhaseLabel = effectiveAuctionPhase === "players"
    ? "FASE DOS DEMAIS JOGADORES"
    : legendsComplete || bothLegendLimitsReached
      ? "LENDAS CONCLUÍDAS • AGUARDANDO CLUBES"
      : "FASE DAS LENDAS";
  const allBudgetsExhausted = participants.length === 2 && rosterCounts.every(p => p.balance < 1);
  const oneRosterComplete = rosterCounts.some(p => p.rosterCount >= 23);
  const completionReady = !lot && bothLegendLimitsReached && rosterCounts.some(p => p.rosterCount < 23) && (allBudgetsExhausted || oneRosterComplete);
  const randomModeReady = !lot && participants.length === 2 && rosterCounts.every(p => p.rosterCount === 0);

  useEffect(() => { if (participant?.club_name) setClubDraft(participant.club_name); }, [participant?.club_name]);

  // Sugere sempre o saldo disponível como teto inicial de cada novo lote.
  useEffect(() => {
    if (lot?.id && participant) setLimit(String(Math.max(0, Number(participant.budget || 0) - Number(participant.spent || 0) + Number(participant.market_credit || 0))));
  }, [lot?.id, participant?.id, participant?.budget, participant?.spent, participant?.market_credit]);

  useEffect(() => { setManualBid(lot ? String(lot.current_winner ? Number(lot.current_bid) + Math.max(1, Math.trunc(Number(increment) || 1)) : Number(lot.starting_bid)) : ""); }, [lot?.id, lot?.current_bid, lot?.current_winner, lot?.starting_bid, increment]);

  useEffect(() => {
    if (!supabase) return;
    supabase.auth.getSession().then(({data}) => setSession(data.session));
    const {data: sub} = supabase.auth.onAuthStateChange((_event, s) => setSession(s));
    return () => sub.subscription.unsubscribe();
  }, []);

  useEffect(() => {
    if (!supabase || !session) return;
    const saved = localStorage.getItem("ldc_profile");
    if (saved) {
      try {
        const p = JSON.parse(saved);
        setProfile(p);
        loadRoom(p.room_id, p.participant_id);
      } catch {}
    }
  }, [session]);

  async function signIn() {
    if (!supabase) return setMessage("Configure primeiro as variáveis do Supabase no arquivo .env.");
    setBusy(true); setMessage("");
    const {data, error} = await supabase.auth.signInAnonymously();
    setBusy(false);
    if (error) setMessage(auctionErrorText(error, lot?.position)); else setSession(data.session);
  }

  async function loadRoom(roomId, participantId) {
    if (!supabase) return;
    const [r, ps, l, rs] = await Promise.all([
      supabase.from("rooms").select("*").eq("id", roomId).single(),
      supabase.from("participants").select("id,display_name,is_host,budget,spent,market_credit,connected,created_at,club_name,club_wiki_title,passed_lot_id").eq("room_id", roomId).order("created_at", {ascending:true}).order("id", {ascending:true}),
      supabase.from("auction_lots").select("*").eq("room_id", roomId).eq("status","open").maybeSingle(),
      supabase.from("roster").select("id,player_name,position,winning_bid,original_cost,roster_status,released_at,participant_id,rating,is_legend,player_id,image_url,created_at").eq("room_id", roomId).order("created_at", {ascending:false})
    ]);
    if (r.error) { setMessage("Sala não encontrada ou sessão expirada."); return; }

    // Enriquece o lote aberto com o cadastro mestre do atleta.
    // Lotes antigos podem ter sido criados antes do preenchimento de fotos e perfil
    // em player_catalog; a interface deve sempre refletir o cadastro atualizado.
    let hydratedLot = l.data || null;
    if (hydratedLot?.player_id) {
      const { data: catalogPlayer, error: catalogError } = await supabase
        .from("player_catalog")
        .select("image_url,image_source_url,profile_source_url,last_club,last_club_country,last_club_season,peak_career,peak_season,peak_club,peak_club_country,peak_club_crest_url,last_club_crest_url,primary_position,secondary_positions")
        .eq("id", hydratedLot.player_id)
        .maybeSingle();

      if (catalogError) {
        console.error("Falha ao carregar perfil do catálogo:", catalogError);
      } else if (catalogPlayer) {
        const profileFields = [
          "image_url", "image_source_url", "profile_source_url",
          "last_club", "last_club_country", "last_club_season",
          "peak_career", "peak_season", "peak_club", "peak_club_country",
          "peak_club_crest_url", "last_club_crest_url",
          "primary_position", "secondary_positions"
        ];
        hydratedLot = {
          ...hydratedLot,
          ...Object.fromEntries(
            profileFields
              .filter(field => catalogPlayer[field] != null && catalogPlayer[field] !== "")
              .map(field => [field, catalogPlayer[field]])
          )
        };
      }
    }

    // Elencos antigos guardam uma cópia da foto no momento da contratação.
    // Busca o cadastro mestre para refletir fotos adicionadas/corrigidas depois,
    // sem alterar o histórico nem exigir uma migração nos registros do elenco.
    const rosterRows = rs.data || [];
    const rosterPlayerIds = [...new Set(rosterRows.map(player => player.player_id).filter(Boolean))];
    let hydratedRoster = rosterRows;
    if (rosterPlayerIds.length) {
      const { data: catalogPhotos, error: rosterPhotoError } = await supabase
        .from("player_catalog")
        .select("id,image_url,image_source_url")
        .in("id", rosterPlayerIds);

      if (rosterPhotoError) {
        console.error("Falha ao atualizar fotos do elenco pelo catálogo:", rosterPhotoError);
      } else {
        const photosByPlayerId = new Map((catalogPhotos || []).map(player => [player.id, player]));
        hydratedRoster = rosterRows.map(player => {
          const catalogPlayer = photosByPlayerId.get(player.player_id);
          if (!catalogPlayer?.image_url) return player;
          return {
            ...player,
            image_url: catalogPlayer.image_url,
            image_source_url: catalogPlayer.image_source_url || player.image_source_url || null
          };
        });
      }
    }

    setRoom(r.data); setParticipants(ps.data || []); setLot(hydratedLot); setRoster(hydratedRoster);
    if (l.data) {
      const {data: bs} = await supabase.from("bids").select("id,lot_id,participant_id,amount,created_at").eq("lot_id", l.data.id).order("amount");
      setBids(bs || []);
    } else setBids([]);
    const {data: priv} = await supabase.rpc("get_my_private_limit");
    setMyPrivate(priv == null ? null : {max_bid:Number(priv)});
    if (l.data) {
      const {data: proxy, error: proxyError} = await supabase
        .from("lot_proxy_settings")
        .select("lot_id,participant_id,bid_mode,max_bid,increment")
        .eq("lot_id", l.data.id)
        .eq("participant_id", participantId)
        .maybeSingle();
      if (proxyError) {
        console.error("Falha ao carregar configuração de disputa:", proxyError);
        setMyProxy(null);
      } else {
        setMyProxy(proxy ? {
          lot_id: proxy.lot_id,
          mode: proxy.bid_mode || "automatic",
          max_bid: proxy.max_bid == null ? null : Number(proxy.max_bid),
          increment: Number(proxy.increment)
        } : null);
      }
      if (!bidModeTouchedRef.current) setBidMode(proxy?.bid_mode || "automatic");
    } else {
      setMyProxy(null);
      if (!bidModeTouchedRef.current) setBidMode("automatic");
    }
  }

  useEffect(() => {
    if (!supabase || !profile?.room_id) return;
    const channel = supabase.channel(`room-${profile.room_id}`)
      .on("postgres_changes", {event:"*", schema:"public", table:"rooms", filter:`id=eq.${profile.room_id}`}, () => loadRoom(profile.room_id, profile.participant_id))
      .on("postgres_changes", {event:"*", schema:"public", table:"participants", filter:`room_id=eq.${profile.room_id}`}, () => loadRoom(profile.room_id, profile.participant_id))
      .on("postgres_changes", {event:"*", schema:"public", table:"auction_lots", filter:`room_id=eq.${profile.room_id}`}, () => loadRoom(profile.room_id, profile.participant_id))
      .on("postgres_changes", {event:"*", schema:"public", table:"roster", filter:`room_id=eq.${profile.room_id}`}, () => loadRoom(profile.room_id, profile.participant_id))
      .subscribe();
    return () => { supabase.removeChannel(channel); };
  }, [profile?.room_id, profile?.participant_id]);

  // Exibe somente imagem previamente conferida e cadastrada para este atleta.
  // Não consulta Wikipedia por nome: homônimos e páginas ambíguas causavam fotos incorretas.
  useEffect(() => {
    setPlayerPhoto(lot?.image_url || "");
  }, [lot?.id, lot?.image_url]);

  useEffect(() => {
    if (!supabase || !lot?.id) return;
    const channel = supabase.channel(`lot-${lot.id}`)
      .on("postgres_changes", {event:"*", schema:"public", table:"bids", filter:`lot_id=eq.${lot.id}`}, () => loadRoom(profile.room_id, profile.participant_id))
      .subscribe();
    return () => { supabase.removeChannel(channel); };
  }, [lot?.id]);

  function auctionErrorText(error, position = lot?.position) {
    const raw = errText(error);
    const normalized = raw.normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase();
    if (!normalized.includes("este jogador nao preenche uma vaga disponivel")) return raw;

    const myPlayers = activeRoster.filter(r => r.participant_id === participant?.id);
    if (myPlayers.length >= 23) {
      return "Seu elenco já possui 23 jogadores. Não há vagas disponíveis para novas contratações.";
    }

    const quotas = {
      "Goleiro": 2,
      "Lateral-direito": 2,
      "Zagueiro": 4,
      "Lateral-esquerdo": 2,
      "Volante": 2,
      "Meio-campo": 3,
      "Atacante": 3
    };
    const quota = quotas[position];
    const count = myPlayers.filter(r => r.position === position).length;
    if (quota && count >= quota) {
      return `Você já preencheu as vagas de ${position} da sua composição principal. Priorize as posições ainda pendentes antes de contratar reservas.`;
    }

    return "Este jogador não pode ser contratado porque não há uma vaga disponível na composição principal do seu elenco.";
  }

  async function runRpc(fn, args, onDone) {
    setBusy(true); setMessage("");
    const {data, error} = await supabase.rpc(fn, args);
    setBusy(false);
    if (error) setMessage(errText(error));
    else { if (onDone) onDone(data); if (profile) loadRoom(profile.room_id, profile.participant_id); }
    return {data, error};
  }

  async function createRoom() {
    if (!name.trim()) return setMessage("Informe seu nome.");
    const selected = CLUBS.find(c=>c.name===clubName);
    if (!selected) return setMessage("Escolha seu clube ou a Seleção Brasileira.");
    setBusy(true); setMessage("");
    const {data,error} = await supabase.rpc("create_auction_room",{p_name:name.trim(),p_budget:Number(budget),p_increment:1,p_player_limit:Number(limit)});
    if(error){setBusy(false);return setMessage(errText(error));}
    const {error:clubError}=await supabase.rpc("set_my_club",{p_club_name:selected.name,p_club_wiki_title:selected.wiki});
    setBusy(false);
    if(clubError)return setMessage("Sala criada, mas não foi possível salvar o clube: "+errText(clubError));
    const p={room_id:data.room_id,participant_id:data.participant_id,display_name:name.trim()};
    localStorage.setItem("ldc_profile",JSON.stringify(p));setProfile(p);setRoomCode(data.room_code);
    await loadRoom(data.room_id,data.participant_id);
  }

  async function joinRoom() {
    if (!name.trim() || !roomCode.trim()) return setMessage("Informe seu nome e o código da sala.");
    const selected=CLUBS.find(c=>c.name===clubName);
    if(!selected)return setMessage("Escolha seu clube ou a Seleção Brasileira.");
    setBusy(true);setMessage("");
    const {data,error}=await supabase.rpc("join_auction_room",{p_code:roomCode.trim().toUpperCase(),p_name:name.trim(),p_budget:Number(budget),p_limit:Number(limit)});
    if(error){setBusy(false);return setMessage(errText(error));}
    const {error:clubError}=await supabase.rpc("set_my_club",{p_club_name:selected.name,p_club_wiki_title:selected.wiki});
    setBusy(false);
    if(clubError)return setMessage("Entrada realizada, mas não foi possível salvar o clube: "+errText(clubError));
    const p={room_id:data.room_id,participant_id:data.participant_id,display_name:name.trim()};
    localStorage.setItem("ldc_profile",JSON.stringify(p));setProfile(p);
    await loadRoom(data.room_id,data.participant_id);
  }

  async function saveMyClub() {
    const selected = CLUBS.find(c => c.name === clubDraft);
    if (!selected || !participant?.id) return setMessage("Escolha um clube válido.");
    const {error} = await supabase.rpc("set_my_club_for_participant", {p_participant_id: participant.id, p_club_name: selected.name, p_club_wiki_title: selected.wiki});
    if (error) return setMessage(errText(error));
    setMessage("Seu clube foi atualizado.");
    await loadRoom(profile.room_id, profile.participant_id);
  }

  async function setMyLimit() {
    if (saveLimitInFlightRef.current) return;
    if (legendBidBlocked) return setMessage("Somente o participante que ainda precisa completar as lendas pode disputar este jogador.");
    if (myBalance <= 0) return setMessage("Seu saldo está zerado. Você não pode configurar lances.");
    if (!lot?.id) return setMessage("Não há jogador em disputa.");

    // Trava síncrona: impede cliques repetidos antes do React atualizar "busy".
    saveLimitInFlightRef.current = true;
    setBusy(true);
    setMessage("");

    try {
      const {data,error} = await supabase.rpc("save_lot_proxy", {
        p_lot_id: lot.id,
        p_max_bid: bidMode === "automatic" ? Number(limit) : null,
        p_increment: Number(increment),
        p_mode: bidMode
      });

      if (error) {
        setMessage(auctionErrorText(error, lot?.position));
        return;
      }

      setMyPrivate(bidMode === "automatic" ? {max_bid:Number(limit)} : null);
      setMyProxy({lot_id:lot.id, mode:bidMode, max_bid:bidMode === "automatic" ? Number(limit) : null, increment:Number(increment)});
      setBidModeTouched(false);
      bidModeTouchedRef.current = false;

      if (data?.resolved && data?.covered) {
        setMessage(data.already_resolved
          ? (data.you_won ? "Disputa automática já estava concluída: você venceu." : "Disputa automática já estava concluída: o adversário venceu.")
          : (data.you_won ? "Disputa automática concluída: você venceu pelo menor valor necessário." : "O adversário venceu automaticamente pelo menor valor necessário."));
      } else if (data?.automatic_reply) {
        setMessage("Configuração salva. O lance automático respondeu à oferta manual.");
      } else if (bidMode === "manual") {
        setMessage("Modo manual ativado. Agora você decide quando e quanto ofertar.");
      } else {
        setMessage(data?.waiting_for_opponent ? "Modo automático salvo em sigilo. Aguardando a configuração do adversário." : "Configuração automática salva. O sistema responderá aos lances manuais dentro do seu limite.");
      }

      if (profile) await loadRoom(profile.room_id, profile.participant_id);
    } catch (e) {
      setMessage(errText(e));
    } finally {
      saveLimitInFlightRef.current = false;
      setBusy(false);
    }
  }

  async function openLot() {
    if (effectiveAuctionPhase === "legends_complete") return setMessage("As lendas foram concluídas, mas a sala ainda aguarda a liberação automática do catálogo de clubes. Atualize a sala ou contate o organizador.");
    if (!isMyDrawTurn) return setMessage(effectiveAuctionPhase === "legends" && forcedLegendDrawerId ? `Somente ${drawTurnName} pode sortear enquanto completa as três lendas.` : `A vez de sortear é de ${drawTurnName}.`);
    if (allBudgetsExhausted) return setMessage("Os saldos disponíveis estão abaixo de R$ 1,00. Use o preenchimento automático dos elencos.");
    await runRpc("open_random_auction_lot", {
      p_participant_id: participant.id
    });
  }

  async function completeRostersRandomly() {
    if (!isHost || !completionReady || lot || !participant?.id) return;
    await runRpc("fill_remaining_rosters_randomly", {
      p_participant_id: participant.id
    });
  }

  async function createRandomRosters() {
    if (!isHost || !randomModeReady || lot || !participant?.id) return;
    await runRpc("create_random_rosters_23", { p_participant_id: participant.id });
  }

  async function bid() {
    if (legendBidBlocked) return setMessage("Somente o participante que ainda precisa completar as lendas pode disputar este jogador.");
    if (myBalance < 1) return setMessage("Seu saldo é inferior a R$ 1,00. Você não pode ofertar.");
    if (myProxy?.mode !== "manual" || myProxy?.lot_id !== lot?.id) return setMessage("Ative o modo manual neste jogador antes de ofertar.");
    if (!Number.isInteger(chosenBid) || chosenBid < nextBid) return setMessage(`Informe um lance inteiro a partir de ${money(nextBid)}.`);
    if (chosenBid > myBalance) return setMessage("Saldo insuficiente para esse lance.");
    await runRpc("place_auction_bid", {p_amount:chosenBid});
  }

  async function pass() {
    if (!participant?.id) return setMessage("Participante não identificado nesta sala.");
    await runRpc("pass_auction_lot", {p_participant_id:participant.id});
  }

  async function respondOverbid(action) {
    if (!lot?.id) return;
    if (action !== "decline" && legendBidBlocked) return setMessage("Somente o participante que ainda precisa completar as lendas pode continuar nesta disputa.");
    const newMax = Number(limit);
    if (action === "automatic" && (!Number.isInteger(newMax) || newMax <= Number(lot.current_bid) || newMax > myBalance)) {
      return setMessage(`Informe um novo máximo inteiro, acima de ${money(lot.current_bid)} e dentro do seu saldo.`);
    }
    setBusy(true); setMessage("");
    if (!participant?.id) return setMessage("Participante não identificado nesta sala.");
    const {data,error} = await supabase.rpc("respond_to_overbid", {
      p_action: action,
      p_new_max: action === "automatic" ? newMax : null,
      p_participant_id: participant.id
    });
    setBusy(false);
    if (error) return setMessage(auctionErrorText(error, lot?.position));
    if (action === "decline") setMessage("Você declinou da disputa. O jogador foi arrematado pelo maior lance atual.");
    else if (action === "manual") {
      setBidMode("manual");
      setMyProxy({lot_id:lot.id,mode:"manual",max_bid:null,increment:Number(increment)});
      setMessage("Você decidiu continuar manualmente. Faça sua próxima oferta.");
    } else {
      setBidMode("automatic");
      setMyProxy({lot_id:lot.id,mode:"automatic",max_bid:newMax,increment:Number(increment)});
      setMessage("Novo limite automático salvo. Você voltou à disputa.");
    }
    if (profile) await loadRoom(profile.room_id,profile.participant_id);
  }

  async function logout() {
    localStorage.removeItem("ldc_profile");
    setProfile(null); setRoom(null); setParticipants([]); setLot(null); setBids([]); setRoster([]); setMyPrivate(null);
  }

  if (!supabase) return <main className="shell"><section className="hero"><div className="logo"><Gavel/></div><p className="eyebrow">JOGO MULTIPLAYER • TESTE PRIVADO</p><h1>LEILÃO DOS <em>CRAQUES</em></h1><p>O projeto está preparado. Falta conectar o banco de dados Supabase para ativar salas, autenticação e lances em tempo real.</p><div className="notice">Configure <code>VITE_SUPABASE_URL</code> e <code>VITE_SUPABASE_ANON_KEY</code> no arquivo <code>.env</code> e execute o SQL de <code>supabase/schema.sql</code>.</div></section></main>;

  if (!session) return <main className="shell"><section className="hero"><div className="logo"><Gavel/></div><p className="eyebrow">JOGO MULTIPLAYER • SALAS PRIVADAS</p><h1>LEILÃO DOS <em>CRAQUES</em></h1><p>Crie uma sala para jogar com Miguel ou entre usando o código recebido.</p><button className="primary" disabled={busy} onClick={signIn}>Entrar no jogo</button></section></main>;

  if (!profile || !room) return <main className="shell"><header className="top"><div className="brand"><Gavel/> LEILÃO DOS CRAQUES</div><span className="pill"><Radio size={14}/> Conexão segura</span></header><section className="join-grid"><article className="panel"><p className="eyebrow">IDENTIFICAÇÃO</p><h2>Quem vai jogar?</h2><label>Seu nome</label><input value={name} onChange={e=>setName(e.target.value)} placeholder="Ex.: Bruno ou Miguel"/><label>Clube que você vai representar</label><select value={clubName} onChange={e=>setClubName(e.target.value)}>{SORTED_CLUBS.map(c=><option key={c.name} value={c.name}>{c.name}</option>)}</select><div className="club-preview"><ClubBadge wiki={CLUBS.find(c=>c.name===clubName)?.wiki} name={clubName} large/><span>{clubName}</span></div><label>Orçamento da sala (R$)</label><select value={budget} onChange={e=>{setBudget(e.target.value);setLimit(e.target.value);}}><option value="250">R$ 250</option><option value="500">R$ 500</option><option value="750">R$ 750</option><option value="1000">R$ 1.000</option></select><small>O orçamento escolhido pelo organizador será aplicado aos dois participantes.</small><label>Seu limite máximo por jogador (R$)</label><input type="number" min="1" value={limit} onChange={e=>setLimit(e.target.value)}/><small>Esse limite é privado. O outro participante não consegue consultá-lo.</small></article><article className="panel"><p className="eyebrow">NOVA DISPUTA</p><h2>Criar sala</h2><p>Você será o administrador da sala e poderá abrir os jogadores para leilão.</p><button className="primary" disabled={busy} onClick={createRoom}><Plus size={17}/> Criar sala privada</button><div className="separator">OU ENTRE EM UMA SALA</div><label>Código de acesso</label><input value={roomCode} onChange={e=>setRoomCode(e.target.value.toUpperCase())} placeholder="Ex.: A7K9P2"/><button className="secondary" disabled={busy} onClick={joinRoom}>Entrar na sala</button></article></section>{message && <p className="message">{message}</p>}</main>;

  return <main className="shell">
    <header className="top"><div className="brand"><Gavel/> LEILÃO DOS CRAQUES</div><div className="top-right"><span className="pill"><Radio size={14}/> Ao vivo</span><button className="icon-button" onClick={logout} title="Sair"><LogOut size={17}/></button></div></header>
    <section className="room-banner"><div><p className="eyebrow">SALA PRIVADA</p><h2>Código: <strong>{room.room_code}</strong></h2><p>Compartilhe este código com o outro computador.</p></div><div className="room-stat"><Users/><b>{participants.length}/2</b><small>participantes</small><span className="pill">{auctionPhaseLabel}</span></div></section>
    <section className="roster-duel" aria-label="Elencos dos participantes">{participants.map((p,index)=>{const teamRoster=activeRoster.filter(r=>r.participant_id===p.id);const invested=teamRoster.reduce((sum,r)=>sum+Number(r.winning_bid||0),0);const balance=Math.max(0,Number(p.budget||0)-Number(p.spent||0)+Number(p.market_credit||0));const colors=clubColors(p.club_name);return <article className="roster-team" key={p.id} style={{"--club-primary":colors[0],"--club-secondary":colors[1]}}><header className="roster-team-head"><div className="roster-team-identity"><ClubBadge wiki={p.club_wiki_title} name={p.club_name} large/><div><p className="eyebrow">JOGADOR {index+1}</p><h2>{p.display_name}</h2><span>{p.club_name||"Clube não selecionado"}</span></div></div><strong className="roster-count">{teamRoster.length}<small>/23</small></strong></header><div className="roster-finance"><div><small>Investido</small><b>{money(invested)}</b></div><div><small>Saldo</small><b>{money(balance)}</b></div></div><RosterPitch players={teamRoster}/><small className="legend-count">Lendas contratadas: {teamRoster.filter(r=>r.is_legend).length}/3</small><div className="roster-list">{teamRoster.length?teamRoster.map((r,i)=><div className="roster-player" key={r.id}><span className="roster-number">{String(i+1).padStart(2,"0")}</span><span className="roster-player-info"><b>{r.player_name}</b><small>{r.is_legend ? "LENDA • " : ""}{r.position}</small></span><strong>{money(r.winning_bid)}</strong></div>):<div className="roster-empty">Nenhum jogador contratado ainda.</div>}</div></article>;})}</section>
    <section className="layout">
      <div className="main-col">
        <article className="auction panel">
          <div className="auction-head"><div className="player-heading"><p className="eyebrow">DISPUTA ATUAL</p><h2>{lot?.player_name || "Aguardando jogador"}</h2><p>{lot ? `${lot.is_legend ? "LENDA • " : ""}${lot.position} • ${lot.nationality || "Craque internacional"} • ${lot.status === "open" ? "Leilão aberto" : lot.status}` : "O administrador pode sortear o próximo craque."}{lot?.rating ? ` • Nota ${lot.rating}/100` : ""}</p>{lot && <div className="player-profile-meta">{lot.last_club ? <p><b>Último clube:</b> {lot.last_club}{lot.last_club_country ? ` • ${lot.last_club_country}` : ""}{lot.last_club_season ? ` • ${lot.last_club_season}` : ""}</p> : <p><b>Último clube:</b> Cadastro em revisão</p>}{lot.peak_career ? <p><b>Melhor fase:</b> {lot.peak_career}{lot.peak_season ? ` • ${lot.peak_season}` : ""}</p> : <p><b>Melhor fase:</b> Cadastro em revisão</p>}</div>}</div>{lot ? <div className="player-photo">{playerPhoto ? <img src={playerPhoto} alt={lot.player_name} referrerPolicy="no-referrer" onError={() => setPlayerPhoto("")} /> : <div className="player-placeholder"><Trophy size={30}/><span>{lot.player_name.slice(0,1)}</span></div>}</div> : <div className="hammer"><Gavel/></div>}</div>
          {lot ? <>
            <div className="price">{money(lot.current_bid || lot.starting_bid)}</div>
            <div className="muted">Valor-base do jogador: {money(lot.base_value ?? lot.starting_bid)}</div>
            <div className="muted">Maior lance público</div>
            {myBalance > 0 ? (legendBidBlocked ? <div className="notice small">Somente o participante que ainda precisa completar as lendas pode disputar este jogador.</div> : <>
              {!positionBlockedForMe && <><div className="bid-settings bid-settings-mode">
                <div className="mode-picker"><label>Como deseja disputar este jogador?</label><select value={bidMode} onChange={e=>{setBidMode(e.target.value);setBidModeTouched(true);bidModeTouchedRef.current=true;}}><option value="automatic">Automático — o sistema oferece por mim</option><option value="manual">Manual — eu escolho cada lance</option></select></div>
                {bidMode === "automatic" ? <>
                  <div><label>Meu valor máximo (R$)</label><input type="number" min="1" max={myBalance} step="1" value={limit} onChange={e=>setLimit(e.target.value)}/></div>
                  <div><label>Incremento automático (R$)</label><input type="number" min="1" step="1" value={increment} onChange={e=>setIncrement(e.target.value)}/></div>
                </> : <div className="manual-mode-hint">Você enviará cada oferta manualmente. Se o adversário estiver no automático, o sistema poderá responder dentro do limite privado dele.</div>}
                <button className="secondary" disabled={busy || (bidMode === "automatic" && (!limit || Number(limit) < Number(lot.starting_bid) || !Number.isInteger(Number(limit)) || Number(limit) > myBalance)) || Number(increment) < 1 || !Number.isInteger(Number(increment))} onClick={setMyLimit}>{bidMode === "automatic" ? "Salvar automático" : "Ativar modo manual"}</button>
              </div>
              <div className="notice small"><ShieldCheck size={16}/> Cada participante escolhe seu modo. Automático responde dentro do teto privado; manual permite escolher cada oferta. Os limites automáticos não são revelados ao adversário.</div></>}
              {positionBlockedForMe && <div className="notice small"><ShieldCheck size={16}/> Você já completou as vagas necessárias para {lot.position}. Este jogador ficará disponível somente para o participante que ainda precisa dessa posição.</div>}
            </>) : <div className="notice small"><ShieldCheck size={16}/> Seu saldo acabou. Você não pode mais ofertar; pode desistir deste jogador para que o adversário conclua o arremate.</div>}
            {lot.awaiting_response_from === participant?.id ? <div className="panel overbid-decision">
              <p className="eyebrow">DECISÃO NECESSÁRIA</p>
              <h3>Seu limite automático foi superado!</h3>
              <p>{legendBidBlocked ? "Você não pode continuar nesta disputa de lenda. Você pode apenas declinar." : "O adversário cobriu seu máximo. Você pode continuar aumentando seu limite, seguir manualmente ou declinar da disputa."}</p>
              <label>Novo máximo automático (R$)</label>
              <input type="number" min={Number(lot.current_bid)+1} step="1" value={limit} onChange={e=>setLimit(e.target.value)}/>
              <div className="decision-actions">
                {!positionBlockedForMe && <><button className="primary" disabled={busy || legendBidBlocked || !Number.isInteger(Number(limit)) || Number(limit)<=Number(lot.current_bid) || Number(limit)>myBalance} onClick={()=>respondOverbid("automatic")}>Aumentar máximo e continuar</button>
                <button className="secondary" disabled={busy || legendBidBlocked} onClick={()=>respondOverbid("manual")}>Continuar manualmente</button></>}
                <button className="danger" disabled={busy} onClick={()=>respondOverbid("decline")}>Declinar da disputa</button>
              </div>
            </div> : lot.awaiting_response_from ? <div className="draw-note"><Gavel size={18}/><span>Aguardando o adversário decidir se continuará na disputa.</span></div> : null}
            {myProxy?.lot_id === lot.id ? <div className="draw-note"><ShieldCheck size={18}/><span>{myProxy.mode === "manual" ? "Modo manual ativo. Você controla seus lances." : "Modo automático ativo. Seu teto e incremento estão protegidos."}</span></div> : <div className="draw-note"><Gavel size={18}/><span>Escolha e ative seu modo de disputa para este jogador.</span></div>}
            {myBalance > 0 && !legendBidBlocked && myProxy?.lot_id === lot.id && myProxy.mode === "manual" && <div className="manual-bid-entry"><label>Seu lance manual (somente valor inteiro em R$)</label><input type="number" min={nextBid} step="1" value={manualBid} onChange={e=>setManualBid(e.target.value)}/><button className="primary" disabled={busy || !Number.isInteger(chosenBid) || chosenBid < nextBid || chosenBid > myBalance} onClick={bid}>Dar lance de {money(chosenBid)}</button><small>Próximo lance mínimo: {money(nextBid)}. Você pode ofertar um valor maior diretamente.</small></div>}
            {!positionBlockedForMe && <div className="manual-bid-entry"><button className="danger" disabled={busy || lot.current_winner === participant?.id} onClick={pass}>{lot.current_winner && lot.current_winner !== participant?.id ? "Declinar e confirmar o arremate do adversário" : "Desistir deste jogador sem comprar"}</button>{lot.current_winner === participant?.id && <small>Você está com o maior lance. Depois de ofertar, aguarde o adversário cobrir ou desistir.</small>}{participant?.passed_lot_id === lot.id && !lot.current_winner && <small>Você já declinou. O jogador será descartado se o outro participante também desistir.</small>}</div>}            <h3>Histórico de lances</h3><div className="bid-list">{bids.slice().reverse().map((b,i)=><div className="bid-row" key={b.id}><span>{participants.find(p=>p.id===b.participant_id)?.display_name || "Participante"}</span><b>{money(b.amount)}</b></div>)}{!bids.length && <small>Nenhum lance registrado.</small>}</div>
          </> : <div className="empty"><Trophy size={28}/><p>Quando o primeiro jogador for colocado em disputa, ele aparecerá aqui.</p></div>}
        </article>
        <article className="panel draw-panel"><p className="eyebrow">{auctionPhaseLabel} • CONTROLE DO SORTEIO</p><h3>{completionReady ? "Completar elenco pendente" : "Próximo lote automático"}</h3><p>{completionReady ? "Os elencos precisam ser completados. O organizador poderá executar o preenchimento automático." : forcedLegendDrawerId ? (isMyDrawTurn ? "Você é o único participante que ainda pode contratar lendas. Você controla os próximos sorteios até completar 3/3." : `${drawTurnName} é o único participante que ainda pode contratar lendas e controla os próximos sorteios.`) : isMyDrawTurn ? "É sua vez! Você pode sortear o próximo atleta depois que a disputa atual for encerrada." : `A vez de sortear é de ${drawTurnName}. Depois, o sorteio passa para você.`}</p><div className="draw-note"><Trophy size={18}/><span>{rosterCounts.map(p => p.display_name + ": " + p.rosterCount + "/23 (" + p.legendCount + "/3 lendas)").join(" • ")}</span></div>{completionReady ? (isHost ? <button className="primary" disabled={busy} onClick={completeRostersRandomly}><Gavel size={17}/> Completar elencos aleatoriamente</button> : <small>Aguardando o organizador completar os elencos.</small>) : <button className="primary" disabled={busy || !isMyDrawTurn || participants.length < 2 || !!lot || allBudgetsExhausted || legendsComplete || (legendsPhaseActive && bothLegendLimitsReached)} onClick={openLot}><Gavel size={17}/> {legendsPhaseActive ? (isMyDrawTurn ? "Sortear próxima lenda" : `Aguardando ${drawTurnName}`) : effectiveAuctionPhase === "players" ? (isMyDrawTurn ? "Sortear próximo jogador" : `Aguardando ${drawTurnName}`) : legendsComplete || bothLegendLimitsReached ? "Fase das lendas concluída" : isMyDrawTurn ? "Sortear próxima lenda" : `Aguardando ${drawTurnName}`}</button>}{randomModeReady && isHost && <button className="secondary" disabled={busy} onClick={createRandomRosters}><Shuffle size={17}/> Montar os dois elencos aleatoriamente (23 jogadores)</button>}</article>
        <RosterMarket supabase={supabase} roomId={profile.room_id} participant={participant} participants={participants} roster={roster} lot={lot} busy={busy} setBusy={setBusy} setMessage={setMessage} onRefresh={()=>loadRoom(profile.room_id,profile.participant_id)} />
        <ChampionshipPortal supabase={supabase} participant={participant} setMessage={setMessage} />
        <MatchCenter supabase={supabase} roomId={profile.room_id} participant={participant} participants={participants} roster={activeRoster} isHost={isHost} setMessage={setMessage} />
      </div>
      <aside className="side-col">
        <article className="panel"><p className="eyebrow">PARTICIPANTES</p>{participants.map(p=><div className="person" key={p.id}><ClubBadge wiki={p.club_wiki_title} name={p.club_name}/><div className="avatar">{p.display_name.slice(0,1).toUpperCase()}</div><div className="person-info"><b>{p.display_name}</b><small>{p.club_name||"Clube não selecionado"}</small><small>{p.is_host?"Organizador":"Participante"}</small><small>Saldo: {money(Math.max(0,Number(p.budget)-Number(p.spent)+Number(p.market_credit||0)))}</small><small>Elenco: {rosterCounts.find(x=>x.id===p.id)?.rosterCount || 0}/23</small>{p.id===participant?.id && <div className="my-club-fixed"><ClubBadge wiki={p.club_wiki_title} name={p.club_name} large/><span><small>Clube definido no início da sala</small><b>{p.club_name || "Clube não selecionado"}</b></span></div>}</div><span className={`dot ${p.connected?"on":""}`}/></div>)}</article>
        <article className="panel"><p className="eyebrow">SEU CAIXA</p><div className="cash"><Wallet/><div><small>Orçamento base</small><b>{money(participant?.budget)}</b></div></div><div className="finance-grid"><div><small>Total investido</small><b>{money(mySpent)}</b></div><div><small>Saldo disponível</small><b className="balance">{money(myBalance)}</b></div><div><small>Crédito de mercado</small><b>{money(participant?.market_credit)}</b></div></div><small>Máximo privado atual: {money(myPrivate?.max_bid)}. Defina um valor diferente para cada jogador em disputa.</small></article>
        <article className="panel room-mural"><div className="mural-heading"><div><p className="eyebrow">ACOMPANHAMENTO DA SALA</p><h3><Activity size={18}/> Mural da Sala</h3></div><span className="pill"><Radio size={13}/> Ao vivo</span></div><div className="mural-status"><div><small>Etapa atual</small><b>{auctionPhaseLabel}</b></div><div><small>Participantes</small><b>{participants.length}/2</b></div></div>{lot ? <div className="mural-current"><span className="mural-icon"><Gavel size={16}/></span><div><small>Em disputa agora</small><b>{lot.player_name}</b><span>{lot.position} • maior lance {money(lot.current_bid || lot.starting_bid)}</span></div></div> : <div className="mural-current"><span className="mural-icon"><Clock3 size={16}/></span><div><small>Leilão</small><b>Aguardando o próximo jogador</b><span>{isMyDrawTurn ? "É sua vez de sortear." : `Aguardando ${drawTurnName} sortear.`}</span></div></div>}<div className="mural-section-title"><TrendingUp size={15}/> Contratações recentes</div><div className="mural-feed">{activeRoster.slice(0,6).map((r,i)=>{const owner=participants.find(p=>p.id===r.participant_id);return <div className="mural-item" key={r.id||`${r.participant_id}-${r.player_name}-${i}`}><span className="mural-rank">{String(i+1).padStart(2,"0")}</span><div><b>{r.player_name}</b><small>{owner?.display_name || "Participante"} • {owner?.club_name || "Clube"}{r.is_legend ? " • Lenda" : ""}</small></div><strong>{money(r.winning_bid)}</strong></div>;})}{!activeRoster.length && <p className="mural-empty">As contratações aparecerão aqui conforme os jogadores forem adquiridos.</p>}</div><div className="mural-footer"><Users size={14}/><span>{rosterCounts.map(p=>`${p.display_name}: ${p.rosterCount}/23`).join(" • ")}</span></div></article>
        
      </aside>
    </section>
    {message && <p className="message">{message}</p>}
    <footer>Leilão dos Craques • Sala privada • Limites individuais e secretos</footer>
  </main>;
}