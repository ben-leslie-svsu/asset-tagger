import { useContext, useEffect, useRef, useState, type FormEvent } from 'react';
import { nameLabel, nameLabelBrother, type NameLabel } from './api';
import { Bars, PrintReady } from './paper';

/** Labels with any name and ID typed in, for a preferred name say. They are only on this page: closed, they are gone. */
export function NameLabels() {
  const ready = useContext(PrintReady);
  const [labels, setLabels] = useState<NameLabel[]>([]);
  const [name, setName] = useState(''); const [id, setId] = useState(''); const [copies, setCopies] = useState('1');
  const [why, setWhy] = useState(''); const [done, setDone] = useState(''); const [busy, setBusy] = useState(false);
  const names = useRef<HTMLInputElement>(null); const ids = useRef<HTMLInputElement>(null);
  useEffect(() => { ready(labels.length > 0); }, [labels.length, ready]);
  useEffect(() => { names.current?.focus(); }, []);

  const add = async (e: FormEvent) => {
    e.preventDefault();
    // Enter goes on to what is still empty. A card scanned into the name is the ID.
    if (/^\d+$/.test(name.trim()) && !id.trim()) { setId(name.trim()); setName(''); return; }
    if (!name.trim()) { names.current?.focus(); return; }
    if (!id.trim()) { ids.current?.focus(); return; }
    try {
      const r = await nameLabel(name, id, Number(copies) || 1);
      if (r.error || !r.label) { setWhy(r.error); return; }
      setLabels((l) => [...l, r.label!]); setName(''); setId(''); setCopies('1'); setWhy(''); names.current?.focus();
    } catch { setWhy('ATS is not answering. Nothing was added.'); }
  };

  // The same name and ID straight to the Brother, with the hand-out label's design. Nothing is kept.
  const brother = async () => {
    if (!name.trim() || !id.trim()) { setWhy('Type the name and the ID first.'); return; }
    setBusy(true); setDone(''); setWhy('');
    try {
      const r = await nameLabelBrother(name, id, Number(copies) || 1);
      if (r.error) setWhy(r.error);
      else { setDone(`${r.copies === 1 ? 'A label' : `${r.copies} labels`} for ${name.trim()} went to the Brother.`); setName(''); setId(''); setCopies('1'); names.current?.focus(); }
    } catch { setWhy('ATS is not answering. Nothing was printed.'); }
    setBusy(false);
  };

  return (
    <div className="name-labels">
      <form className="make" onSubmit={(e) => void add(e)}>
        <h1>Name labels</h1>
        <p>Any name and ID, a preferred name say. Add them to print on paper, or send one straight to the Brother with the hand-out label's design. Nothing is checked against the student list, and nothing is recorded.</p>
        <div className="fields">
          <label className="field">Name<input ref={names} name="name" value={name} maxLength={60} autoComplete="off" spellCheck={false} onChange={(e) => setName(e.target.value)} /></label>
          <label className="field">ID (type or scan it)<input ref={ids} name="id" className="tag" value={id} maxLength={30} autoComplete="off" spellCheck={false} onChange={(e) => setId(e.target.value)} /></label>
          <label className="field">Copies<input name="copies" type="number" min={1} max={20} value={copies} onChange={(e) => setCopies(e.target.value)} /></label>
          <button>Add label</button>
          <button type="button" disabled={busy} onClick={() => void brother()}>{busy ? 'Printing...' : 'Print on the Brother'}</button>
        </div>
        {why && <p className="refused" role="alert">{why}</p>}
        {done && !why && <p className="done" role="status">{done}</p>}
        {labels.length > 0 && <ul>{labels.map((l, i) => <li key={i}>{l.name} <span className="tag">{l.id}</span>{l.copies > 1 && ` (${l.copies} copies)`}{!l.barcode && ' No barcode: this ID is too long for one, or has a letter that can\'t go in one.'} <button type="button" className="link" aria-label={`Remove ${l.name}`} onClick={() => setLabels((all) => all.filter((x) => x !== l))}>Remove</button></li>)}</ul>}
      </form>
      <div className="cards">{labels.flatMap((l, i) => Array.from({ length: l.copies }, (_, n) => <div key={`${i}-${n}`}><b>{l.name}</b>{l.barcode && <Bars svg={l.barcode} text={l.id} />}<span className="tag">{l.id}</span></div>))}</div>
    </div>
  );
}
