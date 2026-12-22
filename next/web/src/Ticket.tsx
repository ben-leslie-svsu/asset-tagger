import { createContext, useContext } from 'react';

/** The helpdesk's address for a ticket, with {ticket} in it. */
export const TicketUrl = createContext('');

/** A ticket number that opens the helpdesk. */
export function Ticket({ number, before = '#' }: { number: string; before?: string }) {
  const url = useContext(TicketUrl);
  if (!number) return null;
  if (!/^https?:\/\//i.test(url)) return <>{before}{number}</>;
  return <a href={url.replaceAll('{ticket}', encodeURIComponent(number))} target="_blank" rel="noreferrer" onClick={(e) => e.stopPropagation()}>{before}{number}</a>;
}
