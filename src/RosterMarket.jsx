import React, { useEffect, useMemo, useState } from "react";
import { ArrowLeftRight, DollarSign, UserX, RefreshCw } from "lucide-react";

const money = n => new Intl.NumberFormat("pt-BR",{style:"currency",currency:"BRL"}).format(Number(n||0));

export default function RosterMarket({supabase,roomId,participant,participants,roster,lot,busy,setBusy,setMessage,onRefresh}) {
  const [offers,setOffers]=useState([]);
  const [catalog,setCatalog]=useState([]);
  const [catalogLoading,setCatalogLoading]=useState(false);
  const [salePlayer,setSalePlayer]=useState("");
  const [askingPrice,setAskingPrice]=useState("");
  const [replacementPlayer,setReplacementPlayer]=useState("");
  const activeRoster=useMemo(()=>roster.filter(r=>(r.roster_status||"active")==="active"),[roster]);
  const myRoster=activeRoster.filter(r=>r.participant_id===participant?.id);
  const other=participants.find(p=>p.id!==participant?.id);
  const myOffers=offers.filter(o=>o.seller_id===participant?.id&&o.transaction_type==="sale");
  const incoming=offers.filter(o=>o.buyer_id===participant?.id&&o.status==="pending");
  const myHistory=offers.filter(o=>o.seller_id===participant?.id||o.buyer_id===participant?.id);
  const available=Number(participant?.budget||0)-Number(participant?.spent||0)+Number(participant?.market_credit||0);
  const selected= myRoster.find(r=>r.id===salePlayer);
  const eligibleCatalog=useMemo(()=>catalog.filter(p=>!activeRoster.some(r=>
    (r.player_name||"").trim().toLocaleLowerCase("pt-BR") === (p.player_name||"").trim().toLocaleLowerCase("pt-BR")
  )),[catalog,activeRoster]);
  const selectedReplacement=eligibleCatalog.find(p=>p.id===replacementPlayer);

  async function loadMarket(){
    const {data,error}=await supabase.from("player_transactions").select("id,roster_id,transaction_type,seller_id,buyer_id,amount,status,created_at,completed_at").eq("room_id",roomId).order("created_at",{ascending:false}).limit(100);
    if(error){setMessage(error.message);return false;}
    setOffers(data||[]);
  }
  async function loadCatalog(){
    setCatalogLoading(true);
    try {
      const {data,error}=await supabase.from("player_catalog")
        .select("id,player_name,position,nationality,rating,image_url,last_club,is_legend")
        .eq("active",true).ilike("nationality","Brasil")
        .order("player_name",{ascending:true});
      if(error){setMessage("Não foi possível carregar o catálogo para reposição: "+error.message);return false;}
      setCatalog(data||[]);
      return true;
    } catch(e) {
      setMessage("Não foi possível carregar o catálogo para reposição: "+(e?.message || "falha de conexão."));
      return false;
    } finally {
      setCatalogLoading(false);
    }
  }
  useEffect(()=>{loadMarket();const ch=supabase.channel("market-"+roomId).on("postgres_changes",{event:"*",schema:"public",table:"player_transactions",filter:"room_id=eq."+roomId},loadMarket).subscribe();return()=>{supabase.removeChannel(ch);};},[roomId]);
  useEffect(()=>{loadCatalog();},[roomId]);

  async function rpc(fn,args,success){
    setBusy(true);setMessage("");
    try {
      const {error}=await supabase.rpc(fn,args);
      if(error){setMessage(error.message);return false;}
      setMessage(success);
      await loadMarket();
      await onRefresh?.();
      return true;
    } catch(e) {
      setMessage(e?.message || "Não foi possível concluir a operação.");
      return false;
    } finally {
      setBusy(false);
    }
  }
  async function createOffer(){
    const price=Number(askingPrice);
    if(!selected||!other)return setMessage("Selecione um jogador e confirme o outro participante.");
    if(!Number.isFinite(price)||price<=0)return setMessage("Informe um preco de venda maior que zero.");
    const ok=await rpc("create_player_sale_offer",{p_room_id:roomId,p_participant_id:participant.id,p_roster_id:selected.id,p_buyer_id:other.id,p_asking_price:price},"Proposta enviada. O comprador precisa aceitar para concluir a transferencia.");
    if(ok){setSalePlayer("");setAskingPrice("");}
  }
  async function respond(id,accept){
    await rpc("respond_player_sale_offer",{p_room_id:roomId,p_participant_id:participant.id,p_transaction_id:id,p_accept:accept},accept?"Compra concluida e jogador transferido.":"Proposta recusada.");
  }
  async function cancel(id){
    await rpc("cancel_player_sale_offer",{p_room_id:roomId,p_participant_id:participant.id,p_transaction_id:id},"Proposta cancelada.");
  }
  async function release(id){
    if(!window.confirm("Dispensar este jogador e receber de volta 100% do custo original?"))return;
    await rpc("release_roster_player",{p_room_id:roomId,p_participant_id:participant.id,p_roster_id:id},"Jogador dispensado. O valor original foi devolvido ao seu credito de mercado.");
  }
  async function openReplacement(){
    if(!selectedReplacement)return setMessage("Selecione um jogador do catálogo.");
    if(lot)return setMessage("Finalize o lote atual antes de abrir uma reposição.");
    const ok=await rpc("open_replacement_auction_lot",{p_room_id:roomId,p_player_id:selectedReplacement.id},"Lote de reposição aberto. A contratação será concluída pelo leilão normal.");
    if(ok)setReplacementPlayer("");
  }
  const statusLabel={pending:"Pendente",accepted:"Concluida",rejected:"Recusada",cancelled:"Cancelada",completed:"Concluida"};
  return <article className="panel market-panel">
    <p className="eyebrow">GESTAO DO ELENCO • MERCADO</p>
    <h3>Negociacoes e reposicoes</h3>
    <div className="finance-grid">
      <div><small>Saldo de leilao</small><b>{money(available)}</b></div>
      <div><small>Credito de mercado</small><b>{money(participant?.market_credit)}</b></div>
    </div>
    <div className="market-section">
      <h4><RefreshCw size={17}/> Reposição pelo catálogo</h4>
      <p>Escolha um atleta brasileiro ainda não contratado. O sistema valida posição, limite do elenco, lendas e saldo antes de abrir um lote normal.</p>
      <label>Jogador para reposição</label>
      <select value={replacementPlayer} onChange={e=>setReplacementPlayer(e.target.value)} disabled={busy||catalogLoading||!!lot}>
        <option value="">{catalogLoading?"Carregando catálogo...":"Selecione um jogador do catálogo"}</option>
        {eligibleCatalog.map(p=><option key={p.id} value={p.id}>{p.player_name} • {p.position}{p.rating? " • Nota "+p.rating:""}{p.last_club?" • "+p.last_club:""}</option>)}
      </select>
      <button className="secondary" disabled={busy||!!lot||!replacementPlayer||catalogLoading} onClick={openReplacement}>Abrir lote normal de reposição</button>
      <small>Crédito de mercado e orçamento são considerados pelo mecanismo normal de lances. A contratação só ocorre quando o lote for concluído.</small>
    </div>
    <div className="market-section">
      <h4><DollarSign size={17}/> Venda manual</h4>
      <label>Jogador do seu elenco</label>
      <select value={salePlayer} onChange={e=>setSalePlayer(e.target.value)}>
        <option value="">Selecione um jogador</option>
        {myRoster.map(p=><option key={p.id} value={p.id}>{p.player_name} • {p.position}</option>)}
      </select>
      <label>Preco solicitado (R$)</label>
      <input type="number" min="1" step="1" value={askingPrice} onChange={e=>setAskingPrice(e.target.value)} placeholder="Defina seu preco"/>
      <button className="secondary" disabled={busy||!salePlayer||!askingPrice||!other} onClick={createOffer}>Enviar proposta ao adversario</button>
      {myOffers.length>0&&<div className="market-transactions"><b>Minhas propostas</b>{myOffers.map(o=><div className="bid-row" key={o.id}><span>{roster.find(r=>r.id===o.roster_id)?.player_name||"Jogador"}<small>{statusLabel[o.status]||o.status}</small></span><b>{money(o.amount)}</b>{o.status==="pending"&&<button className="danger" disabled={busy} onClick={()=>cancel(o.id)}>Cancelar</button>}</div>)}</div>}
    </div>
    {incoming.length>0&&<div className="market-section">
      <h4><ArrowLeftRight size={17}/> Propostas recebidas</h4>
      {incoming.map(o=><div className="market-offer" key={o.id}><div><b>{roster.find(r=>r.id===o.roster_id)?.player_name||"Jogador"}</b><small>{participants.find(p=>p.id===o.seller_id)?.display_name||"Adversario"} • {money(o.amount)}</small></div><div className="decision-actions"><button className="primary" disabled={busy||!!lot||myRoster.length>=23} onClick={()=>respond(o.id,true)}>Aceitar</button><button className="danger" disabled={busy} onClick={()=>respond(o.id,false)}>Recusar</button></div></div>)}
    </div>}
    <div className="market-section">
      <h4><UserX size={17}/> Dispensa integral</h4>
      <p>Ao dispensar, voce recebe 100% do custo original como credito de mercado.</p>
      <div className="market-release-list">{myRoster.map(p=><div className="bid-row" key={p.id}><span>{p.player_name}<small>{p.position} • custo original {money(p.original_cost??p.winning_bid)}</small></span><button className="danger" disabled={busy||!!lot} onClick={()=>release(p.id)}>Dispensar</button></div>)}</div>
    </div>
    {myHistory.length>0&&<div className="market-section">
      <h4>Historico de movimentacoes</h4>
      {myHistory.map(o=><div className="bid-row" key={o.id}>
        <span>{o.transaction_type==="release"?"Dispensa":"Venda"} • {roster.find(r=>r.id===o.roster_id)?.player_name||"Jogador"}<small>{statusLabel[o.status]||o.status} • {new Date(o.created_at).toLocaleString("pt-BR")}</small></span>
        <b>{money(o.amount)}</b>
      </div>)}
    </div>}
  </article>;
}
