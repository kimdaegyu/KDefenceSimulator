// NODE_PATH is intentionally unnecessary; resolve the supplied workspace runtime.
import fs from 'node:fs/promises';
import path from 'node:path';
import { createRequire } from 'node:module';
const require = createRequire(path.resolve(process.env.UI_NODE_MODULES || 'tmp/ui-assets/node_modules', '../runtime-entry.cjs'));
const sharp = require('sharp');
const root=path.resolve(import.meta.dirname,'..');
const vec=path.join(root,'assets/item-icons/vector');
const out=path.join(root,'assets/item-icons/source');
await fs.mkdir(vec,{recursive:true});
const paths={
10050:'<path d="M30 30L70 70M70 30L30 70"/>',
10051:'<path d="M50 22V78M22 50H78"/>',
10052:'<path d="M62 22L34 50L62 78"/>',
10053:'<path d="M38 22L66 50L38 78"/>',
10054:'<path d="M22 38L50 66L78 38"/>',
10055:'<rect x="25" y="44" width="50" height="38" rx="7"/><path d="M34 44V31a16 16 0 0 1 32 0v13M50 59v8"/>',
10056:'<circle cx="50" cy="50" r="33"/><path d="M50 47v22"/><circle cx="50" cy="32" r="4" fill="white" stroke="none"/>',
10057:'<path d="M20 50L41 71L80 29"/>',
10058:'<path d="M38 62L72 20L83 17L80 31L47 71M29 55L55 81M25 76L36 87M31 81L43 69"/>',
10059:'<path d="M72 72A34 34 0 1 1 37 16A30 30 0 0 0 72 72Z"/>',
10060:'<rect x="20" y="25" width="60" height="57" rx="7"/><path d="M34 17v16M66 17v16M20 43h60M35 61l10 10 20-19"/>',
10061:'<path d="M23 44h54v38H23ZM18 33h64v17H18M50 33v49"/><path d="M50 32C22 34 25 8 39 17ZM50 32C78 34 75 8 61 17Z"/>',
10062:'<path d="M22 69L15 30L36 47L50 20L64 47L85 30L78 69ZM25 81H75"/>',
10064:'<path d="M42 68V24L77 17v44M42 38L77 31"/><ellipse cx="31" cy="72" rx="11" ry="8" fill="white" stroke="none"/><ellipse cx="66" cy="65" rx="11" ry="8" fill="white" stroke="none"/>',
10065:'<path d="M18 40h16l20-18v56L34 60H18ZM67 36a20 20 0 0 1 0 28M78 25a35 35 0 0 1 0 50"/>',
10066:'<path d="M42 22L50 44L72 52L50 60L42 82L34 60L12 52L34 44ZM76 14L79 23L88 26L79 29L76 38L73 29L64 26L73 23Z" fill="white" stroke="none"/>',
10067:'<path d="M23 37A31 31 0 1 1 22 64M23 17v22h22"/>'
};
let gear='';
for(let i=0;i<8;i++)gear+='<rect x="43" y="10" width="14" height="22" rx="3" fill="white" stroke="none" transform="rotate('+i*45+' 50 50)"/>';
paths[10063]=gear+'<circle cx="50" cy="50" r="26" stroke-width="17"/>';
for(const [id,body] of Object.entries(paths)){
 const svg='<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 100 100"><g fill="none" stroke="white" stroke-width="7" stroke-linecap="round" stroke-linejoin="round">'+body+'</g></svg>';
 await fs.writeFile(path.join(vec,id+'.svg'),svg);
 await sharp(Buffer.from(svg)).png().toFile(path.join(out,id+'.png'));
}
// Original Robux vector is kept untouched; preserve its original aspect ratio.
const robux=await sharp(path.join(vec,'10068.svg'),{density:768}).resize(800,800,{fit:'inside'}).png().toBuffer({resolveWithObject:true});
await sharp({create:{width:1024,height:1024,channels:4,background:{r:0,g:0,b:0,alpha:0}}}).composite([{input:robux.data,left:Math.floor((1024-robux.info.width)/2),top:Math.floor((1024-robux.info.height)/2)}]).png().toFile(path.join(out,'10068.png'));
// Precise 9-slice geometry: 256 square with constant center and fixed corner radius.
const panel='<svg xmlns="http://www.w3.org/2000/svg" width="256" height="256"><rect x="5" y="5" width="246" height="246" rx="32" fill="#211C30" stroke="#110D1C" stroke-width="6"/><rect x="9" y="9" width="238" height="238" rx="29" fill="#30263F" stroke="#765B9F" stroke-width="6"/><rect x="14" y="14" width="228" height="228" rx="25" fill="none" stroke="#AF94DB" stroke-width="2"/><rect x="19" y="19" width="218" height="218" rx="21" fill="none" stroke="#211C30" stroke-width="3"/></svg>';
await fs.mkdir(path.join(root,'assets/ui-images/vector'),{recursive:true});
await fs.writeFile(path.join(root,'assets/ui-images/vector/panel-9slice.svg'),panel);
await sharp(Buffer.from(panel)).png().toFile(path.join(root,'assets/ui-images/source/panel-9slice.png'));
console.log('18 glyph PNG/SVG + original Robux PNG + precise 9-slice panel created');
