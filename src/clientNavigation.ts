export function navigateInternal(path:string,replace=false){
 const target=new URL(path,window.location.origin);
 if(target.origin!==window.location.origin||!['/','/account','/account/'].includes(target.pathname))return false;
 const url=target.pathname+target.search+target.hash;
 if(replace)window.history.replaceState({platoInternal:true},'',url);
 else window.history.pushState({platoInternal:true},'',url);
 window.dispatchEvent(new PopStateEvent('popstate',{state:window.history.state}));
 window.requestAnimationFrame(()=>{
  if(target.hash){let id=target.hash.slice(1);try{id=decodeURIComponent(id)}catch{}document.getElementById(id)?.scrollIntoView()}
  else window.scrollTo({top:0,behavior:'auto'});
 });
 return true;
}
