import React from 'react';
import PublicSiteHeader from './PublicSiteHeader';
import { ArrowRight } from 'lucide-react';
type Props={backHref?:string;backLabel?:string;showBack?:boolean};
export default function TemporaryPageHeader({backHref='/series3',backLabel='بازگشت به صفحه سری سوم',showBack=true}:Props){
 return <><PublicSiteHeader current="tournaments"/><div className="public-back-row" dir="rtl"><a className="public-back-link" href="/"><ArrowRight size={15}/>بازگشت به صفحه اصلی</a>{showBack&&backHref!=='/'&&<a className="public-back-link" style={{marginInlineStart:8}} href={backHref}>{backLabel}</a>}</div></>;
}
