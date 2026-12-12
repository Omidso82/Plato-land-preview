import React from 'react';
import Series4PublicDashboard, {type PublicData} from './Series4PublicDashboard';

export default function Work10AcceptancePreview({fixtureData}: {fixtureData: PublicData}) {
  return <>
    <aside role="note" aria-label="محیط پذیرش ایزوله Work 10" style={{margin:'12px auto',width:'calc(100% - 28px)',maxWidth:1180,padding:'12px 16px',border:'1px solid #80662f',borderRadius:10,background:'#211c12',color:'#f4d98d',textAlign:'center',fontSize:13,lineHeight:1.9}}>
      پیش‌نمایش پذیرش Work 10 · داده‌های کاملاً مصنوعی · فقط‌خواندنی · بدون فراخوانی API یا دیتابیس
    </aside>
    <Series4PublicDashboard fixtureData={fixtureData}/>
  </>;
}
