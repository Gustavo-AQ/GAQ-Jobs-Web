import { useEffect, useState, type FormEvent } from 'react'
import { request, type Auth, type Vaga, type Lista, type Resumo, type Registro, type Status, type Categoria } from './api'

const statuses: Record<Status,string> = {
  NAO_AVALIADA: 'Não avaliada', INTERESSE: 'Interesse', DESCARTADA: 'Descartada',
  INSCRITO: 'Inscrito', EM_PROCESSO: 'Em processo', ENTREVISTA: 'Entrevista',
  TESTE_TECNICO: 'Teste técnico', OFERTA: 'Oferta recebida',
  REPROVADO: 'Reprovado', CONTRATADO: 'Contratado'
}
// Cada status tem um tom fixo, usado igual em todo o painel (lei da semelhança).
const statusTone: Record<Status,string> = {
  NAO_AVALIADA: 'neutral', INTERESSE: 'info', DESCARTADA: 'muted',
  INSCRITO: 'progress', EM_PROCESSO: 'progress', ENTREVISTA: 'warn', TESTE_TECNICO: 'warn',
  OFERTA: 'good', REPROVADO: 'bad', CONTRATADO: 'good'
}
const validStatuses = Object.keys(statuses) as Status[]
const availabilities: Record<string,string> = { ATIVA:'Ativa', EXPIRADA:'Expirada', DESCONHECIDA:'Desconhecida' }
const adLabels: Record<string,string> = { ATIVA:'Anúncio ativo', EXPIRADA:'Anúncio expirado', DESCONHECIDA:'Anúncio não verificado' }
const models: Record<string,string> = { REMOTO:'Remoto', HIBRIDO:'Híbrido', PRESENCIAL:'Presencial', NAO_INFORMADO:'Não informado' }
const contracts: Record<string,string> = { CLT:'CLT', PJ:'PJ', ESTAGIO:'Estágio', TRAINEE:'Trainee', TEMPORARIO:'Temporário' }
const periods: Record<string,string> = { all:'Qualquer data', '7':'Últimos 7 dias', '30':'Últimos 30 dias', '90':'Últimos 90 dias', custom:'Personalizado' }
const historyTypes: Record<string,string> = { CANDIDATURA:'Candidatura', DISPONIBILIDADE:'Disponibilidade', NOTIFICACAO:'Notificação' }
const tabs: Record<Categoria,string> = {
  all:'Todas as vagas', new:'Para avaliar', applied:'Candidaturas', expired:'Expiradas sem inscrição'
}
const emptySummary: Resumo = { total:0, para_avaliar:0, interesse:0, inscricoes:0, entrevistas:0, descartadas:0, expiradas:0 }

function dateOnly(value:Date) {
  return [value.getFullYear(), String(value.getMonth()+1).padStart(2,'0'), String(value.getDate()).padStart(2,'0')].join('-')
}
function daysAgo(days:number) {
  const d=new Date(); d.setDate(d.getDate()-days); return dateOnly(d)
}
function formatDate(value:string|null|undefined) {
  if (!value) return 'Não informado'
  const d=new Date(value); return isNaN(d.getTime()) ? value : d.toLocaleDateString('pt-BR')
}
function relativeDate(value:string|null|undefined) {
  if (!value) return ''
  const d=new Date(value); if (isNaN(d.getTime())) return value
  const days=Math.floor((Date.now()-d.getTime())/86400000)
  if (days<=0) return 'hoje'
  if (days===1) return 'ontem'
  if (days<7) return 'há '+days+' dias'
  return d.toLocaleDateString('pt-BR')
}
function safeLink(value:string|null|undefined) {
  if (!value) return null
  try { const u=new URL(value); return ['http:','https:'].includes(u.protocol) ? u.href : null } catch { return null }
}
function money(value:number, currency:string) {
  try { return new Intl.NumberFormat('pt-BR',{style:'currency',currency,maximumFractionDigits:0}).format(value) }
  catch { return value.toLocaleString('pt-BR')+' '+currency }
}
function salary(v:Vaga) {
  if (v.salario_min==null && v.salario_max==null) return null
  if (v.salario_min!=null && v.salario_max!=null) {
    return money(v.salario_min,v.moeda)+' – '+money(v.salario_max,v.moeda)
  }
  return v.salario_min!=null ? 'A partir de '+money(v.salario_min,v.moeda) : 'Até '+money(v.salario_max!,v.moeda)
}
function scoreTone(score:number|null) {
  if (score===null) return 'none'
  return score>=80 ? 'high' : score>=60 ? 'mid' : 'low'
}
function statusLabel(value:string|null) {
  if (!value) return '—'
  return statuses[value as Status] ?? availabilities[value] ?? value.charAt(0)+value.slice(1).toLowerCase().replace(/_/g,' ')
}
function isMobile() {
  return window.matchMedia('(max-width: 767px)').matches
}

function StatusBadge({status}:{status:Status}) {
  return <span className={'badge tone-'+statusTone[status]}>{statuses[status]}</span>
}
function Score({value}:{value:number|null}) {
  return <span className={'score score-'+scoreTone(value)} title="Aderência ao seu perfil">{value===null?'—':value+'%'}</span>
}

function Login({onLogin}:{onLogin:(data:Auth)=>void}) {
  const [email,setEmail]=useState('')
  const [password,setPassword]=useState('')
  const [error,setError]=useState('')
  const [busy,setBusy]=useState(false)
  async function submit(event:FormEvent) {
    event.preventDefault(); setBusy(true); setError('')
    try {
      const auth=await request<Auth>('/api/v1/auth/login',{
        method:'POST',body:JSON.stringify({email,senha:password})
      })
      setPassword(''); onLogin(auth)
    } catch (e) { setError(e instanceof Error ? e.message:'Não foi possível entrar') }
    finally { setBusy(false) }
  }
  return <div className="login-scene">
    <form className="login-box" onSubmit={submit}>
      <div className="brand"><span className="brand-symbol">G</span><span>GAQ Jobs</span></div>
      <h1>Acesso restrito</h1>
      <p>Entre para acompanhar as vagas e candidaturas cadastradas pelo Grok.</p>
      <label htmlFor="login-email">E-mail</label>
      <input id="login-email" type="email" autoComplete="username" value={email} onChange={e=>setEmail(e.target.value)} required />
      <label htmlFor="login-password">Senha</label>
      <input id="login-password" type="password" autoComplete="current-password" value={password} onChange={e=>setPassword(e.target.value)} required />
      {error && <div className="error" role="alert">{error}</div>}
      <button className="primary-button" type="submit" disabled={busy}>{busy?'Autenticando...':'Entrar'}</button>
      <small>Cadastro desativado. O administrador é criado no servidor.</small>
    </form>
  </div>
}

export default function App() {
  const [auth,setAuth]=useState<Auth|null>(null)
  const [checking,setChecking]=useState(true)
  const [collapsed,setCollapsed]=useState(false)
  const [filtersOpen,setFiltersOpen]=useState(false)
  const [tab,setTab]=useState<Categoria>('all')
  const [term,setTerm]=useState('')
  const [model,setModel]=useState('')
  const [contract,setContract]=useState('')
  const [availability,setAvailability]=useState('')
  const [applStatus,setApplStatus]=useState('')
  const [minScore,setMinScore]=useState(0)
  const [period,setPeriod]=useState('all')
  const [start,setStart]=useState('')
  const [end,setEnd]=useState('')
  const [sort,setSort]=useState('recent')
  const [page,setPage]=useState(0)
  const [reload,setReload]=useState(0)
  const [items,setItems]=useState<Vaga[]>([])
  const [total,setTotal]=useState(0)
  const [summary,setSummary]=useState<Resumo>(emptySummary)
  const [selectedId,setSelectedId]=useState<number|null>(null)
  const [sheetOpen,setSheetOpen]=useState(false)
  const [detail,setDetail]=useState<Vaga|null>(null)
  const [history,setHistory]=useState<Registro[]>([])
  const [editStatus,setEditStatus]=useState<Status>('NAO_AVALIADA')
  const [editAvail,setEditAvail]=useState('DESCONHECIDA')
  const [editNotes,setEditNotes]=useState('')
  const [busy,setBusy]=useState(false)
  const [loading,setLoading]=useState(false)
  const [error,setError]=useState('')
  const [notice,setNotice]=useState('')
  const [detailRefresh,setDetailRefresh]=useState(0)
  const pageSize=25

  useEffect(()=>{
    request<Auth>('/api/v1/auth/me')
      .then(setAuth).catch(()=>setAuth(null)).finally(()=>setChecking(false))
  },[])

  useEffect(()=>{
    if (!auth) return
    let active=true
    request<Resumo>('/api/v1/resumo').then(r=>{if(active)setSummary(r)}).catch(()=>{})
    return ()=>{active=false}
  },[auth,reload])

  useEffect(()=>{
    if (!auth) return
    let active=true
    const p=new URLSearchParams({
      categoria:tab, ordenar:sort, limite:String(pageSize), offset:String(page*pageSize)
    })
    if(term.trim())p.set('termo',term.trim())
    if(model)p.set('modelo',model)
    if(contract)p.set('contrato',contract)
    if(applStatus)p.set('status_candidatura',applStatus)
    if(availability)p.set('disponibilidade',availability)
    if(minScore>0)p.set('aderencia_min',String(minScore))
    const init=period==='custom' ? start : period==='all' ? '' : daysAgo(Number(period))
    const finish=period==='custom' ? end : ''
    if(init)p.set('inicio',init)
    if(finish)p.set('fim',finish)
    setLoading(true);setError('')
    const timer=setTimeout(()=>{
      request<Lista>('/api/v1/vagas?'+p.toString())
        .then(data=>{
          if(!active)return
          setItems(data.vagas);setTotal(data.total)
          setSelectedId(prev=>data.vagas.some(x=>x.id===prev)?prev:(data.vagas[0]?.id??null))
        })
        .catch(e=>{if(active)setError(e instanceof Error?e.message:'Erro ao carregar vagas')})
        .finally(()=>{if(active)setLoading(false)})
    },250)
    return ()=>{active=false;clearTimeout(timer)}
  },[auth,tab,sort,page,term,model,contract,availability,applStatus,minScore,period,start,end,reload])

  useEffect(()=>{
    if (!auth || selectedId===null) {setDetail(null);setHistory([]);return}
    let active=true
    Promise.all([
      request<Vaga>('/api/v1/vagas/'+selectedId),
      request<{historico:Registro[]}>('/api/v1/vagas/'+selectedId+'/historico')
    ]).then(([v,h])=>{
      if(!active)return
      setDetail(v);setHistory(h.historico);setEditStatus(v.status_candidatura);setEditAvail(v.status_disponibilidade)
      setEditNotes(v.observacoes??'')
    }).catch(e=>{if(active)setError(e instanceof Error?e.message:'Falha ao carregar detalhes')})
    return ()=>{active=false}
  },[auth,selectedId,detailRefresh])

  // No celular o detalhe abre em tela cheia; o "voltar" do Android fecha a tela.
  useEffect(()=>{
    if(!sheetOpen)return
    document.body.classList.add('no-scroll')
    const onPop=()=>setSheetOpen(false)
    window.addEventListener('popstate',onPop)
    return ()=>{document.body.classList.remove('no-scroll');window.removeEventListener('popstate',onPop)}
  },[sheetOpen])

  useEffect(()=>{
    if(!notice)return
    const t=setTimeout(()=>setNotice(''),3500)
    return ()=>clearTimeout(t)
  },[notice])

  function openJob(id:number) {
    setSelectedId(id);setNotice('')
    if(isMobile()&&!sheetOpen){window.history.pushState({gaqSheet:true},'');setSheetOpen(true)}
  }
  function closeSheet() {
    if(window.history.state?.gaqSheet)window.history.back()
    else setSheetOpen(false)
  }
  function filterChanged(setter:(value:string)=>void,value:string) {
    setter(value);setPage(0)
  }
  function goTo(category:Categoria, status='', avail='') {
    setTab(category);setApplStatus(status);setAvailability(avail);setPage(0)
  }
  function reset() {
    setTerm('');setModel('');setContract('');setAvailability('');setApplStatus('');setMinScore(0)
    setPeriod('all');setStart('');setEnd('');setPage(0)
  }
  async function save(patch?:Partial<{status_candidatura:Status;status_disponibilidade:string}>) {
    if(!auth || !detail || busy || auth.usuario.papel!=='ADMIN')return
    setBusy(true);setNotice('');setError('')
    const body=patch ?? {status_candidatura:editStatus, status_disponibilidade:editAvail, observacoes:editNotes}
    try {
      await request('/api/v1/vagas/'+detail.id,{method:'PATCH', body:JSON.stringify(body)},auth.csrf_token)
      setNotice(patch?'Vaga atualizada.':'Alterações salvas.')
      setReload(n=>n+1);setDetailRefresh(n=>n+1)
    } catch (e) {setError(e instanceof Error?e.message:'Não foi possível salvar')}
    finally {setBusy(false)}
  }
  async function logout(){
    if(!auth)return
    try {await request('/api/v1/auth/logout',{method:'POST'},auth.csrf_token)}
    finally {setAuth(null);setDetail(null);setItems([])}
  }

  if(checking)return <div className="loading-scene">Carregando GAQ Jobs…</div>
  if(!auth)return <Login onLogin={setAuth} />

  const isAdmin=auth.usuario.papel==='ADMIN'
  const original=safeLink(detail?.url)
  const dirty=!!detail&&(editStatus!==detail.status_candidatura||editAvail!==detail.status_disponibilidade||editNotes!==(detail.observacoes??''))

  // Os cinco grupos não se sobrepõem e somam o total (fechamento + região comum).
  const funnel:[string,number,string,()=>void,boolean][]=[
    ['Para avaliar',summary.para_avaliar,'accent',()=>goTo('new','NAO_AVALIADA'),tab==='new'&&applStatus==='NAO_AVALIADA'],
    ['Interesse',summary.interesse,'info',()=>goTo('new','INTERESSE'),tab==='new'&&applStatus==='INTERESSE'],
    ['Inscrições',summary.inscricoes,'progress',()=>goTo('applied'),tab==='applied'&&!applStatus],
    ['Descartadas',summary.descartadas,'muted',()=>goTo('all','DESCARTADA'),tab==='all'&&applStatus==='DESCARTADA'],
    ['Expiradas',summary.expiradas,'expired',()=>goTo('expired'),tab==='expired'&&!applStatus],
  ]

  const chips:[string,()=>void][]=[]
  if(term.trim())chips.push(['“'+term.trim()+'”',()=>filterChanged(setTerm,'')])
  if(model)chips.push([models[model],()=>filterChanged(setModel,'')])
  if(contract)chips.push([contracts[contract],()=>filterChanged(setContract,'')])
  if(applStatus)chips.push([statuses[applStatus as Status],()=>filterChanged(setApplStatus,'')])
  if(availability)chips.push(['Anúncio: '+availabilities[availability],()=>filterChanged(setAvailability,'')])
  if(minScore>0)chips.push(['Aderência ≥ '+minScore+'%',()=>{setMinScore(0);setPage(0)}])
  if(period!=='all')chips.push([period==='custom'?'Período personalizado':periods[period],()=>{setPeriod('all');setStart('');setEnd('');setPage(0)}])
  const advancedCount=chips.length-(term.trim()?1:0)

  const firstItem=total===0?0:page*pageSize+1
  const lastItem=Math.min((page+1)*pageSize,total)
  const navItems:[Categoria,string,string][]=[['all','Todas','▦'],['new','Avaliar','◎'],['applied','Candidaturas','✓']]

  return <div className="app-shell">
    <aside className={'sidebar '+(collapsed?'sidebar-collapsed':'')}>
      <div className="side-header">
        <div className="brand"><span className="brand-symbol">G</span>{!collapsed&&<span>GAQ Jobs</span>}</div>
        <button className="icon-button" title={collapsed?'Expandir menu':'Recolher menu'} aria-label={collapsed?'Expandir menu lateral':'Recolher menu lateral'} onClick={()=>setCollapsed(v=>!v)}>{collapsed?'›':'‹'}</button>
      </div>
      <nav className="sidebar-nav" aria-label="Seções">
        {navItems.map(([value,label,icon])=>{
          const count=value==='all'?summary.total:value==='new'?summary.para_avaliar+summary.interesse:summary.inscricoes
          return <button key={value} className={tab===value?'active':''} aria-current={tab===value?'page':undefined} title={tabs[value]} onClick={()=>goTo(value)}>
            <span className="nav-icon" aria-hidden="true">{icon}</span>
            {!collapsed&&<span className="nav-label">{label}</span>}
            {!collapsed&&<span className="nav-count">{count}</span>}
          </button>
        })}
      </nav>
      <div className="side-footer">
        {!collapsed&&<div className="user-email" title={auth.usuario.email}>{auth.usuario.email}</div>}
        <button title="Sair" aria-label="Sair da conta" onClick={()=>void logout()}><span className="nav-icon" aria-hidden="true">↪</span>{!collapsed&&<span className="nav-label">Sair</span>}</button>
      </div>
    </aside>

    <main className="content">
      <header className="topbar">
        <h1>Suas oportunidades</h1>
        <p>{summary.para_avaliar>0
          ? <><strong>{summary.para_avaliar}</strong> {summary.para_avaliar===1?'vaga espera':'vagas esperam'} sua avaliação</>
          : 'Nenhuma vaga pendente de avaliação'}</p>
      </header>

      <section className="funnel" aria-label="Resumo das vagas">
        <div className="funnel-head">
          <span>Total de vagas</span><strong>{summary.total}</strong>
          {summary.entrevistas>0&&<span className="funnel-note">{summary.entrevistas} em entrevista</span>}
        </div>
        <div className="funnel-bar" aria-hidden="true">
          {funnel.map(([label,value,tone])=>value>0&&<span key={label} className={'seg tone-'+tone} style={{flexGrow:value}} />)}
        </div>
        <div className="funnel-legend">
          {funnel.map(([label,value,tone,onClick,active])=>
            <button key={label} className={'legend-item'+(active?' active':'')} aria-pressed={active} onClick={onClick}>
              <span className={'dot tone-'+tone} aria-hidden="true" /><span className="legend-label">{label}</span><strong>{value}</strong>
            </button>
          )}
        </div>
      </section>

      <section className="filters" aria-label="Filtros">
        <div className="search">
          <span className="search-icon" aria-hidden="true">⌕</span>
          <input type="search" aria-label="Buscar vagas" placeholder="Cargo, empresa ou #ID da vaga" value={term} onChange={e=>filterChanged(setTerm,e.target.value)} />
          <button className={'filter-toggle'+(filtersOpen?' open':'')} type="button" aria-expanded={filtersOpen} aria-controls="gaq-filter-fields" onClick={()=>setFiltersOpen(v=>!v)}>
            <span aria-hidden="true">☰</span><span className="filter-toggle-label">Filtros</span>{advancedCount>0&&<span className="count-pill">{advancedCount}</span>}
          </button>
        </div>
        <div id="gaq-filter-fields" className={'filter-fields'+(filtersOpen?' open':'')}>
          <div className="filter-grid">
            <label>Status da candidatura<select value={applStatus} onChange={e=>filterChanged(setApplStatus,e.target.value)}>
              <option value="">Todos</option>
              {validStatuses.map(s=><option key={s} value={s}>{statuses[s]}</option>)}
            </select></label>
            <label>Modalidade<select value={model} onChange={e=>filterChanged(setModel,e.target.value)}>
              <option value="">Todas</option>
              {Object.entries(models).map(([v,l])=><option key={v} value={v}>{l}</option>)}
            </select></label>
            <label>Contrato<select value={contract} onChange={e=>filterChanged(setContract,e.target.value)}>
              <option value="">Todos</option>
              {Object.entries(contracts).map(([v,l])=><option key={v} value={v}>{l}</option>)}
            </select></label>
            <label>Anúncio<select value={availability} onChange={e=>filterChanged(setAvailability,e.target.value)}>
              <option value="">Todos</option>
              {Object.entries(availabilities).map(([v,l])=><option key={v} value={v}>{l}</option>)}
            </select></label>
            <label>Data da coleta<select value={period} onChange={e=>filterChanged(setPeriod,e.target.value)}>
              {Object.entries(periods).map(([v,l])=><option key={v} value={v}>{l}</option>)}
            </select></label>
            <label>Aderência mínima<div className="range">
              <input type="range" min="0" max="100" step="5" value={minScore} aria-label="Aderência mínima" onChange={e=>{setMinScore(Number(e.target.value));setPage(0)}} />
              <span>{minScore}%</span>
            </div></label>
          </div>
          {period==='custom'&&<div className="custom-dates">
            <label>De<input type="date" value={start} onChange={e=>filterChanged(setStart,e.target.value)} /></label>
            <label>Até<input type="date" value={end} onChange={e=>filterChanged(setEnd,e.target.value)} /></label>
          </div>}
        </div>
        {chips.length>0&&<div className="chips">
          {chips.map(([label,remove])=><button key={label} className="chip" onClick={remove} aria-label={'Remover filtro '+label}>{label}<span aria-hidden="true">×</span></button>)}
          <button className="chip-clear" onClick={reset}>Limpar tudo</button>
        </div>}
      </section>

      <div className="list-title">
        <h2>{tabs[tab]}</h2>
        <div className="list-tools">
          <span className="list-count" aria-live="polite">{loading?'Atualizando…':total+' '+(total===1?'vaga':'vagas')}</span>
          <select aria-label="Ordenar vagas" value={sort} onChange={e=>filterChanged(setSort,e.target.value)}>
            <option value="recent">Mais recentes</option><option value="score">Maior aderência</option>
            <option value="oldest">Mais antigas</option><option value="cargo">Cargo A–Z</option>
          </select>
        </div>
      </div>
      {error&&<div className="error" role="alert">{error}</div>}

      <div className="main-grid">
        <section className={'job-list'+(loading?' is-loading':'')} aria-label="Vagas">
          {loading&&items.length===0&&[0,1,2,3].map(i=><div key={i} className="job skeleton" aria-hidden="true" />)}
          {!loading&&items.length===0&&<div className="empty">
            <strong>Nenhuma vaga encontrada</strong>
            <span>Tente remover algum filtro ou buscar por outro termo.</span>
            {chips.length>0&&<button className="soft-button" onClick={reset}>Limpar filtros</button>}
          </div>}
          {items.map(v=>{
            const expired=v.status_disponibilidade==='EXPIRADA'
            return <button key={v.id} className={'job'+(selectedId===v.id?' selected':'')+(expired?' is-expired':'')} onClick={()=>openJob(v.id)}>
              <div className="job-heading">
                <div className="job-title"><strong>{v.cargo}</strong><small>{v.empresa}</small></div>
                <Score value={v.aderencia} />
              </div>
              <div className="job-meta">
                <StatusBadge status={v.status_candidatura} />
                {expired&&<span className="badge tone-expired">Expirada</span>}
                <span className="meta-text">{[v.modelo?models[v.modelo]??v.modelo:null,v.tipo_contrato].filter(Boolean).join(' · ')||'Modalidade não informada'}</span>
                <span className="meta-date">{relativeDate(v.primeira_coleta)}</span>
              </div>
            </button>
          })}
          {total>pageSize&&<div className="pagination">
            <button className="soft-button" disabled={page===0} onClick={()=>setPage(p=>Math.max(p-1,0))}>‹ Anterior</button>
            <span>{firstItem}–{lastItem} de {total}</span>
            <button className="soft-button" disabled={(page+1)*pageSize>=total} onClick={()=>setPage(p=>p+1)}>Próxima ›</button>
          </div>}
        </section>

        <section className={'job-detail'+(sheetOpen?' sheet-open':'')} aria-label="Detalhes da vaga">
          {!detail?<p className="muted detail-empty">Selecione uma vaga para ver os detalhes.</p>:<>
            <div className="sheet-bar">
              <button className="back-button" onClick={closeSheet} aria-label="Voltar para a lista">‹ Voltar</button>
            </div>

            <div className="detail-head">
              <div className="detail-title">
                <h2>{detail.cargo}</h2>
                <p className="muted detail-sub">
                  <span>{detail.empresa} · via {detail.fonte} ·</span>
                  <button className="id-chip" title="Copiar ID da vaga" aria-label={'Copiar ID da vaga #'+detail.id}
                    onClick={()=>navigator.clipboard.writeText('#'+detail.id).then(()=>setNotice('ID #'+detail.id+' copiado.')).catch(()=>setError('Não foi possível copiar.'))}>
                    #{detail.id}<svg className="copy-icon" aria-hidden="true" viewBox="0 0 16 16" width="12" height="12" fill="none" stroke="currentColor" strokeWidth="1.6" strokeLinejoin="round"><rect x="5.5" y="5.5" width="8" height="8" rx="1.5"/><path d="M10.5 5.5V3.5a1 1 0 0 0-1-1h-6a1 1 0 0 0-1 1v6a1 1 0 0 0 1 1h2"/></svg>
                  </button>
                </p>
              </div>
              <Score value={detail.aderencia} />
            </div>
            <div className="job-meta detail-badges">
              <StatusBadge status={detail.status_candidatura} />
              <span className={'badge '+(detail.status_disponibilidade==='EXPIRADA'?'tone-expired':detail.status_disponibilidade==='ATIVA'?'tone-good':'tone-neutral')}>
                {adLabels[detail.status_disponibilidade]??'Anúncio '+detail.status_disponibilidade.toLowerCase()}
              </span>
            </div>

            <div className="detail-cta">
              {original
                ? <a className="primary-button" href={original} target="_blank" rel="noopener noreferrer">Abrir vaga original ↗</a>
                : <span className="muted">Sem link válido para a vaga.</span>}
              {original&&<button className="soft-button" onClick={()=>navigator.clipboard.writeText(original).then(()=>setNotice('Link copiado.')).catch(()=>setError('Não foi possível copiar.'))}>Copiar link</button>}
            </div>

            {isAdmin&&<div className="quick-actions" aria-label="Ações rápidas">
              <span className="section-label">Ações rápidas</span>
              <div className="quick-grid">
                <button className="quick tone-progress" disabled={busy||detail.status_candidatura==='INSCRITO'} onClick={()=>void save({status_candidatura:'INSCRITO'})}>✓ Me inscrevi</button>
                <button className="quick tone-info" disabled={busy||detail.status_candidatura==='INTERESSE'} onClick={()=>void save({status_candidatura:'INTERESSE'})}>★ Interesse</button>
                <button className="quick tone-muted" disabled={busy||detail.status_candidatura==='DESCARTADA'} onClick={()=>void save({status_candidatura:'DESCARTADA'})}>✕ Descartar</button>
                <button className="quick tone-expired" disabled={busy||detail.status_disponibilidade==='EXPIRADA'} onClick={()=>void save({status_disponibilidade:'EXPIRADA'})}>⌛ Expirada</button>
              </div>
            </div>}
            {notice&&<div className="success" role="status">{notice}</div>}

            <div className="info-grid">
              <div><span>Modalidade</span><strong>{detail.modelo?models[detail.modelo]??detail.modelo:'Não informado'}</strong></div>
              <div><span>Contrato</span><strong>{detail.tipo_contrato||'Não informado'}</strong></div>
              <div><span>Salário</span><strong>{salary(detail)??'Não informado'}</strong></div>
              <div><span>Local</span><strong>{[detail.cidade,detail.uf].filter(Boolean).join(', ')||detail.pais||'Não informado'}</strong></div>
              <div><span>Coletada em</span><strong>{formatDate(detail.primeira_coleta)}</strong></div>
              <div><span>Fonte</span><strong>{detail.fonte}</strong></div>
            </div>

            <div className="detail-section">
              <h3>Habilidades pedidas</h3>
              {detail.habilidades_pedidas
                ? <div className="skill-list">{detail.habilidades_pedidas.split(/[,;]/).map(s=>s.trim()).filter(Boolean).map(s=><span key={s}>{s}</span>)}</div>
                : <p className="muted">Não informadas</p>}
            </div>
            {detail.o_que_falta&&<div className="detail-section gap-box">
              <h3>O que falta para você</h3><p>{detail.o_que_falta}</p>
            </div>}
            <details className="detail-section description">
              <summary>Descrição completa</summary>
              <p className="copy-text prewrap">{detail.descricao||'Sem descrição cadastrada.'}</p>
            </details>

            <div className="detail-section editor">
              <h3>Acompanhamento</h3>
              <div className="editor-grid">
                <label className="editor-label">Status da candidatura
                  <select disabled={!isAdmin} value={editStatus} onChange={e=>setEditStatus(e.target.value as Status)}>
                    {validStatuses.map(s=><option key={s} value={s}>{statuses[s]}</option>)}
                  </select>
                </label>
                <label className="editor-label">Anúncio
                  <select disabled={!isAdmin} value={editAvail} onChange={e=>setEditAvail(e.target.value)}>
                    {Object.entries(availabilities).map(([v,l])=><option key={v} value={v}>{l}</option>)}
                  </select>
                </label>
              </div>
              <label className="editor-label">Observações pessoais
                <textarea disabled={!isAdmin} rows={3} value={editNotes} onChange={e=>setEditNotes(e.target.value)} placeholder="Registre informações e próximos passos." />
              </label>
              {isAdmin&&<button className={'primary-button save-button'+(dirty?'':' is-idle')} disabled={busy||!dirty} onClick={()=>void save()}>
                {busy?'Salvando…':dirty?'Salvar alterações':'Nada para salvar'}
              </button>}
            </div>

            <div className="detail-section">
              <h3>Histórico</h3>
              {history.length===0?<p className="muted">Sem alterações registradas.</p>:<ol className="timeline">
                {history.map(h=><li key={h.id}>
                  <div className="timeline-head">
                    <span className="timeline-type">{historyTypes[h.tipo]??h.tipo}</span>
                    <strong>{statusLabel(h.status_anterior)} → {statusLabel(h.status_novo)}</strong>
                  </div>
                  <small>{formatDate(h.alterado_em)} · {h.alterado_por}</small>
                  {h.observacao&&<p>{h.observacao}</p>}
                </li>)}
              </ol>}
            </div>
          </>}
        </section>
      </div>
    </main>
  </div>
}
