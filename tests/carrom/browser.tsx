import React from 'react';
import {createRoot} from 'react-dom/client';
import PublicKnockoutDiagram from '../../src/PublicKnockoutDiagram';
import {publicBracketForDiagram} from '../../src/publicTournamentReadAdapter';
import type {PublishedTournament} from '../../src/publishedTournament';
const root=createRoot(document.getElementById('root')!);
const view=new URLSearchParams(location.search).get('view');
fetch('/tests/carrom/browser-data/carrom-'+view+'.json').then(r=>r.json()).then((doc:PublishedTournament)=>{
  root.render(<main style={{maxWidth:'100%',padding:8,boxSizing:'border-box'}}><PublicKnockoutDiagram bracket={publicBracketForDiagram(doc.bracket!)}/></main>);
});
