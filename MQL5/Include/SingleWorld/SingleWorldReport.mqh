//+------------------------------------------------------------------+
//|                                           SingleWorldReport.mqh  |
//|  Reads a saved MT5 Strategy Tester report (HTML or SpreadsheetML |
//|  XML), extracts the Deals table and rebuilds positions so the    |
//|  SingleWorld evaluator can judge EAs without their source code   |
//|  (e.g. paid MQL5 Market EAs, which ship as .ex5 only).           |
//|                                                                  |
//|  The report has no position IDs or magic numbers. Positions are  |
//|  rebuilt from in/out deals: a closing deal is matched to an open |
//|  entry with the same remaining volume (earliest first), else     |
//|  FIFO. Totals per window and concurrency are exact. With several |
//|  identical open positions, which one a stop closed is a best     |
//|  guess, which can shift PnL between overlapping trades.          |
//+------------------------------------------------------------------+
#ifndef SINGLEWORLD_REPORT_MQH
#define SINGLEWORLD_REPORT_MQH

#include "SingleWorldEvaluator.mqh"

struct SWDeal
  {
   datetime          time;
   ulong             deal;
   ulong             order;
   double            sl;          // stop loss of the order behind this deal; 0 = none, -1 = not in the report
   string            symbol;
   string            type;        // buy / sell / balance / ...
   string            dir;         // in / out / in/out / out by
   double            volume;
   double            price;
   double            commission;
   double            fee;
   double            swap;
   double            profit;
   double            balance;
   string            comment;
  };

struct SWLot
  {
   int               trade;       // index in the trades array
   int               dir;
   double            vol;
  };

//+------------------------------------------------------------------+
//| Read a text file in any of the encodings MT5 writes reports in   |
//+------------------------------------------------------------------+
string SW_Utf16ToString(const uchar &b[],const int start,const int size)
  {
   int n=(size-start)/2;
   if(n<=0)
      return("");
   ushort u[];
   ArrayResize(u,n);
   for(int i=0;i<n;i++)
      u[i]=(ushort)(b[start+2*i] | (b[start+2*i+1]<<8));
   return(ShortArrayToString(u,0,n));
  }

//+------------------------------------------------------------------+
bool SW_ReadReportText(const string fileName,string &text,string &where,string &err)
  {
   text="";
   where="";
   err="";
   for(int pass=0;pass<2;pass++)
     {
      bool common=(pass==1);
      int flags=FILE_READ|FILE_BIN|FILE_SHARE_READ;
      if(common)
         flags|=FILE_COMMON;
      int h=FileOpen(fileName,flags);
      if(h==INVALID_HANDLE)
         continue;
      int sz=(int)FileSize(h);
      uchar b[];
      if(sz>0)
         FileReadArray(h,b,0,sz);
      FileClose(h);
      where=(common ? "Common\\Files\\" : "MQL5\\Files\\")+fileName;
      if(sz<16)
        {
         err=where+" is empty.";
         return(false);
        }
      if(b[0]=='P' && b[1]=='K')
        {
         err=where+" is an .xlsx (zip) workbook, which MQL5 can't read. Save the tester report as HTML instead.";
         return(false);
        }
      if(b[0]==0xFF && b[1]==0xFE)
         text=SW_Utf16ToString(b,2,sz);
      else
         if(b[0]==0xEF && b[1]==0xBB && b[2]==0xBF)
            text=CharArrayToString(b,3,sz-3,CP_UTF8);
         else
           {
            //--- UTF-16LE without BOM shows up as lots of zero bytes at odd offsets
            int probe=MathMin(sz,4000),zeros=0;
            for(int i=1;i<probe;i+=2)
               if(b[i]==0)
                  zeros++;
            text=(zeros>probe/4 ? SW_Utf16ToString(b,0,sz) : CharArrayToString(b,0,sz,CP_UTF8));
           }
      return(StringLen(text)>0);
     }
   err="Report file '"+fileName+"' not found in MQL5\\Files or Common\\Files.";
   return(false);
  }

//+------------------------------------------------------------------+
//| Cell helpers                                                     |
//+------------------------------------------------------------------+
string SW_CellText(const string raw)
  {
   string out="";
   bool   inTag=false;
   int    n=StringLen(raw);
   for(int i=0;i<n;i++)
     {
      ushort ch=StringGetCharacter(raw,i);
      if(ch=='<')
         inTag=true;
      else
         if(ch=='>')
            inTag=false;
         else
            if(!inTag)
               out+=ShortToString(ch);
     }
   StringReplace(out,"&nbsp;"," ");
   StringReplace(out,"&#160;"," ");
   StringReplace(out,"&lt;","<");
   StringReplace(out,"&gt;",">");
   StringReplace(out,"&quot;","\"");
   StringReplace(out,"&amp;","&");
   StringReplace(out,ShortToString(160)," ");
   StringReplace(out,"\r"," ");
   StringReplace(out,"\n"," ");
   StringReplace(out,"\t"," ");
   StringTrimLeft(out);
   StringTrimRight(out);
   return(out);
  }

double SW_Num(const string s)
  {
   string t=s;
   StringReplace(t," ","");
   StringReplace(t,",","");   // thousands separators, if any
   return(StringToDouble(t));
  }

bool SW_LooksLikeDateTime(const string s)
  {
   // "YYYY.MM.DD HH:MM" or "YYYY.MM.DD HH:MM:SS"
   if(StringLen(s)<16)
      return(false);
   return(StringGetCharacter(s,4)=='.' && StringGetCharacter(s,7)=='.' &&
          StringGetCharacter(s,10)==' ' && StringGetCharacter(s,13)==':');
  }

//+------------------------------------------------------------------+
//| Deal-row recognition shared by the HTML, Excel-XML and XLSX      |
//| readers: each reader turns the report into rows of cell strings  |
//| and feeds them here. Deals rows = >=12 cells, first a datetime.  |
//+------------------------------------------------------------------+
class CSWDealCollector
  {
private:
   int               m_cOrder;         // Deals table: order number
   int               m_oTime,m_oOrder,m_oSL;   // Orders table: open time, order number, S / L (-1 = header not seen)
   ulong             m_ordId[];
   double            m_ordSL[];
   int               m_cTime,m_cDeal,m_cSym,m_cType,m_cDir,m_cVol,m_cPrice,m_cComm,m_cFee,m_cSwap,m_cProfit,m_cBal,m_cComment;
   int               m_minCells;
   int               m_unknownDir;
   bool              m_inDeals;        // the Deals header was seen: the Results section is behind us
public:
   SWDeal            deals[];
   string            expert;           // "Expert:" value from the report's Settings section
   double            eqDD;             // "Equity Drawdown Relative" in % (floating drawdown); -1 = not in the report
                     CSWDealCollector(void) { Init(); }
   void              Init(void)
     {
      //--- default English column layout of the Deals table
      m_cOrder=7;
      m_oTime=-1;
      m_oOrder=-1;
      m_oSL=-1;
      ArrayResize(m_ordId,0);
      ArrayResize(m_ordSL,0);
      m_cTime=0; m_cDeal=1; m_cSym=2; m_cType=3; m_cDir=4; m_cVol=5; m_cPrice=6;
      m_cComm=8; m_cFee=-1; m_cSwap=9; m_cProfit=10; m_cBal=11; m_cComment=12;
      m_minCells=12;
      m_unknownDir=0;
      ArrayResize(deals,0);
      expert="";
      eqDD=-1.0;
      m_inDeals=false;
     }
   void              AddRow(string &cells[],int nc);
   int               Finish(string &err,string &warn);
   void              SortByDeal(void);
   void              ReadOrder(const string &cells[],const int nc);
   void              LinkStops(void);
  };

//+------------------------------------------------------------------+
//| Excel stores dates as serial days since 1899-12-30               |
//+------------------------------------------------------------------+
string SW_FixExcelDate(const string s)
  {
   if(SW_LooksLikeDateTime(s))
      return(s);
   double v=StringToDouble(s);
   if(v>30000.0 && v<80000.0)
      return(TimeToString((datetime)(long)MathRound((v-25569.0)*86400.0),TIME_DATE|TIME_SECONDS));
   return(s);
  }

//+------------------------------------------------------------------+
void CSWDealCollector::AddRow(string &cells[],int nc)
  {
//--- Settings section: "Expert:" followed by the EA name in a later cell
   if(expert=="")
     {
      int f=0;
      while(f<nc && cells[f]=="")
         f++;
      if(f<nc && cells[f]=="Expert:")
         for(int k=f+1;k<nc;k++)
            if(cells[k]!="")
              {
               expert=cells[k];
               break;
              }
     }
//--- Results section: "Equity Drawdown Relative:" followed by "31.25% (484.29)". Relative = the largest drawdown in %,
//    the same definition SimDrawdown uses for closed trades ("Maximal" is the largest in money).
   if(!m_inDeals && eqDD<0)
      for(int f=0;f<nc;f++)
         if(cells[f]=="Equity Drawdown Relative:")
           {
            for(int k=f+1;k<nc;k++)
               if(cells[k]!="")
                 {
                  int pc=StringFind(cells[k],"%");
                  if(pc>0)
                     eqDD=SW_Num(StringSubstr(cells[k],0,pc));
                  break;
                 }
            break;
           }
   if(!m_inDeals)
      ReadOrder(cells,nc);
   if(nc<m_minCells)
      return;
//--- header row of the Deals table: remap columns by name (handles extra columns such as Fee)
   bool hasDir=false,hasProfit=false;
   for(int k=0;k<nc;k++)
     {
      string h=cells[k];
      StringToLower(h);
      if(h=="direction")
         hasDir=true;
      if(h=="profit")
         hasProfit=true;
     }
   if(hasDir && hasProfit)
     {
      m_cFee=-1;
      int mx=0;
      for(int k=0;k<nc;k++)
        {
         string h=cells[k];
         StringToLower(h);
         if(h=="time")             m_cTime=k;
         else if(h=="deal")        m_cDeal=k;
         else if(h=="symbol")      m_cSym=k;
         else if(h=="type")        m_cType=k;
         else if(h=="direction")   m_cDir=k;
         else if(h=="order")       m_cOrder=k;
         else if(h=="volume")      m_cVol=k;
         else if(h=="price")       m_cPrice=k;
         else if(h=="commission")  m_cComm=k;
         else if(h=="fee")         m_cFee=k;
         else if(h=="swap")        m_cSwap=k;
         else if(h=="profit")      m_cProfit=k;
         else if(h=="balance")     m_cBal=k;
         else if(h=="comment")     m_cComment=k;
         if(h!="comment" && h!="" && k>mx)
            mx=k;
        }
      m_minCells=mx+1;
      //--- anything collected before the Deals header came from other tables. In .xlsx every row is padded to
      //    the full width, so Orders rows (same datetime first column) slipped through as bogus deals.
      ArrayResize(deals,0);
      m_unknownDir=0;
      m_inDeals=true;
      return;
     }
   if(m_cTime>=nc)
      return;
   string t=SW_FixExcelDate(cells[m_cTime]);
   if(!SW_LooksLikeDateTime(t))
      return;
//--- pad short rows (trailing empty cells omitted)
   int need=MathMax(m_cComment,MathMax(m_cBal,m_cProfit))+1;
   while(nc<need)
     {
      ArrayResize(cells,nc+1);
      cells[nc++]="";
     }
   SWDeal d;
   d.time      =StringToTime(t);
   d.deal      =(ulong)StringToInteger(cells[m_cDeal]);
   d.order     =(m_cOrder<nc ? (ulong)StringToInteger(cells[m_cOrder]) : 0);
   d.sl        =-1.0;
   d.symbol    =cells[m_cSym];
   d.type      =cells[m_cType];
   StringToLower(d.type);
   d.dir       =cells[m_cDir];
   StringToLower(d.dir);
   d.volume    =SW_Num(cells[m_cVol]);
   d.price     =SW_Num(cells[m_cPrice]);
   d.commission=SW_Num(cells[m_cComm]);
   d.fee       =(m_cFee>=0 ? SW_Num(cells[m_cFee]) : 0.0);
   d.swap      =SW_Num(cells[m_cSwap]);
   d.profit    =SW_Num(cells[m_cProfit]);
   d.balance   =SW_Num(cells[m_cBal]);
   d.comment   =cells[m_cComment];
   if((d.type=="buy" || d.type=="sell") &&
      d.dir!="in" && d.dir!="out" && d.dir!="in/out" && d.dir!="out by")
      m_unknownDir++;
   int m=ArraySize(deals);
   ArrayResize(deals,m+1);
   deals[m]=d;
  }

//+------------------------------------------------------------------+
//| Orders table (listed before the Deals table): order number -> SL |
//+------------------------------------------------------------------+
void CSWDealCollector::ReadOrder(const string &cells[],const int nc)
  {
   if(m_oSL<0)
     {
      //--- header row: "Open Time | Order | Symbol | ... | S / L | T / P | ..."
      int ct=-1,co=-1,cs=-1;
      for(int k=0;k<nc;k++)
        {
         string h=cells[k];
         StringToLower(h);
         StringReplace(h," ","");
         if(h=="opentime")
            ct=k;
         if(h=="order")
            co=k;
         if(h=="s/l")
            cs=k;
        }
      if(ct>=0 && co>=0 && cs>=0)
        {
         m_oTime=ct;
         m_oOrder=co;
         m_oSL=cs;
        }
      return;
     }
   if(nc<=m_oTime || nc<=m_oOrder || nc<=m_oSL)
      return;
   if(!SW_LooksLikeDateTime(SW_FixExcelDate(cells[m_oTime])))
      return;
   ulong id=(ulong)StringToInteger(cells[m_oOrder]);
   if(id==0)
      return;
   int n=ArraySize(m_ordId);
   ArrayResize(m_ordId,n+1,2000);
   ArrayResize(m_ordSL,n+1,2000);
   m_ordId[n]=id;
   m_ordSL[n]=SW_Num(cells[m_oSL]);       // empty or 0.00 = no stop loss
  }

//--- give every deal the stop loss of its order
void CSWDealCollector::LinkStops(void)
  {
   int no=ArraySize(m_ordId);
   if(no==0)
      return;
   long key[][2];
   ArrayResize(key,no);
   for(int i=0;i<no;i++)
     {
      key[i][0]=(long)m_ordId[i];
      key[i][1]=i;
     }
   ArraySort(key);
   for(int d=0;d<ArraySize(deals);d++)
     {
      long want=(long)deals[d].order;
      if(want==0)
         continue;
      int lo=0,hi=no-1;
      while(lo<hi)
        {
         int mid=(lo+hi)/2;
         if(key[mid][0]<want)
            lo=mid+1;
         else
            hi=mid;
        }
      if(key[lo][0]==want)
         deals[d].sl=m_ordSL[(int)key[lo][1]];
     }
  }

//--- price distance from an entry deal to its stop (0 when the stop already locks in a profit)
double SW_StopDistance(const SWDeal &d)
  {
   if(d.sl<0)
      return(SW_SL_UNKNOWN);
   if(d.sl<1e-12)
      return(SW_SL_NONE);
   double dist=(d.type=="buy" ? d.price-d.sl : d.sl-d.price);
   return(MathMax(0.0,dist));
  }

//+------------------------------------------------------------------+
//| Put the deals in the order they happened (= deal number). MT5    |
//| lists them by ORDER number: with pending orders that is not time |
//| order, and pairing in row order gave exits before their entries. |
//+------------------------------------------------------------------+
void CSWDealCollector::SortByDeal(void)
  {
   int  n=ArraySize(deals);
   bool sorted=true;
   for(int i=0;i<n;i++)
     {
      if(deals[i].deal==0)
         return;                          // no usable deal numbers: keep the report's order
      if(i>0 && deals[i].deal<deals[i-1].deal)
         sorted=false;
     }
   if(sorted)
      return;
   long key[][2];
   ArrayResize(key,n);
   SWDeal tmp[];
   ArrayResize(tmp,n);
   for(int i=0;i<n;i++)
     {
      key[i][0]=(long)deals[i].deal;
      key[i][1]=i;
      tmp[i]=deals[i];
     }
   ArraySort(key);
   for(int i=0;i<n;i++)
      deals[i]=tmp[(int)key[i][1]];
  }

//+------------------------------------------------------------------+
int CSWDealCollector::Finish(string &err,string &warn)
  {
   SortByDeal();
   LinkStops();
   err="";
   warn="";
   if(ArraySize(deals)==0)
     {
      err="No Deals table found in the report. Make sure you saved the BACKTEST report (Backtest tab -> right-click -> Report).";
      return(-1);
     }
   if(m_unknownDir>0)
      warn=StringFormat("%d deal(s) had an unrecognised Direction value (localised report?). Switch the terminal to "
                        "English (View -> Languages), save the report again and rerun.",m_unknownDir);
   return(ArraySize(deals));
  }

//+------------------------------------------------------------------+
//| Parse an HTML / Excel-2003-XML report. Returns deals or -1       |
//+------------------------------------------------------------------+
int SW_ParseReportDeals(const string &text,SWDeal &deals[],string &err,string &warn)
  {
   ArrayResize(deals,0);
   err="";
   warn="";
   string low=text;
   StringToLower(low);
   int len=StringLen(low);

   string rowTag,cellTag,cellClose;
   if(StringFind(low,"<td")>=0)
     { rowTag="<tr"; cellTag="<td"; cellClose="</td"; }
   else
      if(StringFind(low,"<cell")>=0)
        { rowTag="<row"; cellTag="<cell"; cellClose="</cell"; }
      else
        {
         err="This doesn't look like an MT5 tester report (no HTML table or Excel XML rows found).";
         return(-1);
        }

   CSWDealCollector col;
   int pos=0;
   while(pos<len)
     {
      int r=StringFind(low,rowTag,pos);
      if(r<0)
         break;
      int rClose=StringFind(low,"</"+StringSubstr(rowTag,1),r);
      int rNext =StringFind(low,rowTag,r+StringLen(rowTag));
      int rEnd  =len;
      if(rClose>=0)
         rEnd=rClose;
      if(rNext>=0 && rNext<rEnd)
         rEnd=rNext;
      pos=rEnd+1;

      string cells[];
      int    nc=0;
      int    p=r;
      while(true)
        {
         int c=StringFind(low,cellTag,p);
         if(c<0 || c>=rEnd)
            break;
         int gt=StringFind(low,">",c);
         if(gt<0 || gt>=rEnd)
            break;
         //--- SpreadsheetML skips empty cells using ss:Index="n" (1-based)
         string tag=StringSubstr(low,c,gt-c);
         int ix=StringFind(tag,"ss:index=\"");
         if(ix>=0)
           {
            int target=(int)StringToInteger(StringSubstr(tag,ix+10,6))-1;
            while(nc<target && nc<64)
              {
               ArrayResize(cells,nc+1);
               cells[nc++]="";
              }
           }
         int ce =StringFind(low,cellClose,gt);
         int nxt=StringFind(low,cellTag,gt);
         int cEnd=rEnd;
         if(ce>=0 && ce<cEnd)
            cEnd=ce;
         if(nxt>=0 && nxt<cEnd)
            cEnd=nxt;
         ArrayResize(cells,nc+1);
         cells[nc++]=SW_CellText(StringSubstr(text,gt+1,cEnd-gt-1));
         p=cEnd;
        }
      col.AddRow(cells,nc);
     }
   int n=col.Finish(err,warn);
   if(n>0)
     {
      ArrayResize(deals,n);
      for(int i=0;i<n;i++)
         deals[i]=col.deals[i];
     }
   return(n);
  }

//+------------------------------------------------------------------+
//| Position reconstruction                                          |
//+------------------------------------------------------------------+
int SW_NewTrade(SWTrade &tr[],const ulong id,const datetime t,const int dir,const double vol,const double money)
  {
   int k=ArraySize(tr);
   ArrayResize(tr,k+1);
   SW_InitTrade(tr[k],id);
   tr[k].openTime=t;
   tr[k].closeTime=t;
   tr[k].dir=dir;
   tr[k].volume=vol;
   tr[k].pnl=money;
   return(k);
  }

//--- close `vol` of open lots in direction posDir; distribute money pro rata; returns matched volume
double SW_CloseLots(SWLot &lots[],SWTrade &tr[],const int posDir,const double vol,const double money,const datetime t)
  {
   int    take_idx[];
   double take_vol[];
   double need=vol;
//--- 1) exact remaining-volume match, earliest first (typical SL/TP close of one hedged position)
   int exact=-1;
   for(int l=0;l<ArraySize(lots);l++)
      if(lots[l].dir==posDir && MathAbs(lots[l].vol-need)<1e-8)
        { exact=l; break; }
   if(exact>=0)
     {
      ArrayResize(take_idx,1);
      ArrayResize(take_vol,1);
      take_idx[0]=exact;
      take_vol[0]=need;
      need=0;
     }
//--- 2) otherwise FIFO
   else
      for(int l=0;l<ArraySize(lots) && need>1e-9;l++)
        {
         if(lots[l].dir!=posDir || lots[l].vol<=1e-9)
            continue;
         double tk=MathMin(lots[l].vol,need);
         int n=ArraySize(take_idx);
         ArrayResize(take_idx,n+1);
         ArrayResize(take_vol,n+1);
         take_idx[n]=l;
         take_vol[n]=tk;
         need-=tk;
        }
   double matched=0;
   for(int i=0;i<ArraySize(take_idx);i++)
      matched+=take_vol[i];
   for(int i=0;i<ArraySize(take_idx);i++)
     {
      int l=take_idx[i];
      int k=lots[l].trade;
      lots[l].vol-=take_vol[i];
      tr[k].pnl+=money*(take_vol[i]/matched);
      if(t>tr[k].closeTime)
         tr[k].closeTime=t;
     }
//--- drop fully closed lots
   int w=0;
   for(int l=0;l<ArraySize(lots);l++)
      if(lots[l].vol>1e-9)
         lots[w++]=lots[l];
   ArrayResize(lots,w);
   return(matched);
  }

//+------------------------------------------------------------------+
//| Deals -> trades for one symbol. Returns number of trades         |
//+------------------------------------------------------------------+
int SW_BuildTradesFromDeals(const SWDeal &deals[],const string symbol,SWTrade &tr[],double &deposit,string &note)
  {
   ArrayResize(tr,0);
   deposit=0;
   SWLot lots[];
   int  used=0,orphans=0;
   bool haveBalanceDeal=false;
   double firstBalance=0;
   bool   firstSeen=false;
   datetime lastTime=0;
   for(int i=0;i<ArraySize(deals);i++)
     {
      if(deals[i].type=="balance")
        {
         deposit+=deals[i].profit;
         haveBalanceDeal=true;
         continue;
        }
      if(deals[i].type!="buy" && deals[i].type!="sell")
         continue;
      if(!firstSeen)
        {
         firstSeen=true;
         firstBalance=deals[i].balance-deals[i].profit-deals[i].commission-deals[i].swap-deals[i].fee;
        }
      if(deals[i].symbol!=symbol)
         continue;
      used++;
      lastTime=MathMax(lastTime,deals[i].time);
      int    dealDir=(deals[i].type=="buy" ? 1 : -1);
      double money  =deals[i].profit+deals[i].commission+deals[i].swap+deals[i].fee;
      string d      =deals[i].dir;
      if(d=="in")
        {
         int k=SW_NewTrade(tr,deals[i].deal,deals[i].time,dealDir,deals[i].volume,money);
         tr[k].slDist=SW_StopDistance(deals[i]);
         int n=ArraySize(lots);
         ArrayResize(lots,n+1);
         lots[n].trade=k;
         lots[n].dir=dealDir;
         lots[n].vol=deals[i].volume;
        }
      else
         if(d=="out" || d=="out by")
           {
            double m=SW_CloseLots(lots,tr,-dealDir,deals[i].volume,money,deals[i].time);
            if(m<=1e-9)
              {
               SW_NewTrade(tr,deals[i].deal,deals[i].time,-dealDir,deals[i].volume,money);
               orphans++;
              }
           }
         else
            if(d=="in/out")   // netting reversal: close the old side, open the rest
              {
               double m=SW_CloseLots(lots,tr,-dealDir,deals[i].volume,money,deals[i].time);
               double rest=deals[i].volume-m;
               if(rest>1e-9)
                 {
                  int k=SW_NewTrade(tr,deals[i].deal,deals[i].time,dealDir,rest,(m<=1e-9 ? money : 0.0));
                  tr[k].slDist=SW_StopDistance(deals[i]);
                  int n=ArraySize(lots);
                  ArrayResize(lots,n+1);
                  lots[n].trade=k;
                  lots[n].dir=dealDir;
                  lots[n].vol=rest;
                 }
              }
     }
//--- anything still open at the end of the report
   int stillOpen=0;
   for(int l=0;l<ArraySize(lots);l++)
     {
      int k=lots[l].trade;
      if(!tr[k].isOpen)
         stillOpen++;
      tr[k].isOpen=true;
      tr[k].closeTime=MathMax(tr[k].closeTime,lastTime);
     }
   if(!haveBalanceDeal || deposit<=0)
      deposit=firstBalance;
   note=StringFormat("%d deals -> %d positions (in/out matched)",used,ArraySize(tr));
   if(orphans>0)
      note+=StringFormat(", %d unmatched exits",orphans);
   if(stillOpen>0)
      note+=StringFormat(", %d still open",stillOpen);
   return(ArraySize(tr));
  }

//+------------------------------------------------------------------+
//| Money per 1.0 of price move per 1.0 lot, measured from the deals |
//| so it is in the tester's own deposit currency.                   |
//| Works on flat-to-flat cycles per direction: from no position to  |
//| no position, profit = value x sum(direction x price x volume),   |
//| whichever entry each exit belonged to. Pairing single trades     |
//| goes wrong on grids that close several equal lots at once.       |
//| Returns the median over cycles weighted by size; 0 = unknown.    |
//+------------------------------------------------------------------+
void SW_AddCycle(double &val[],double &wgt[],const double profit,const double move)
  {
   if(MathAbs(move)<1e-12)
      return;
   double v=profit/move;
   if(v<=0)
      return;
   int n=ArraySize(val);
   ArrayResize(val,n+1,1000);
   ArrayResize(wgt,n+1,1000);
   val[n]=v;
   wgt[n]=MathAbs(move);
  }

double SW_ValuePerPrice(const SWDeal &deals[],const string symbol)
  {
   double val[],wgt[];
   ArrayResize(val,0);
   ArrayResize(wgt,0);
   double vol[2],move[2],prof[2];          // [0] buy positions, [1] sell positions
   for(int s=0;s<2;s++)
     {
      vol[s]=0;
      move[s]=0;
      prof[s]=0;
     }
   for(int i=0;i<ArraySize(deals);i++)
     {
      if(deals[i].symbol!=symbol || (deals[i].type!="buy" && deals[i].type!="sell"))
         continue;
      int    side=(deals[i].type=="buy" ? 0 : 1);
      double dir =(side==0 ? 1.0 : -1.0);
      double v   =deals[i].volume;
      double px  =deals[i].price;
      double rest=0;                       // volume that opens on the deal's own side
      if(deals[i].dir=="in")
         rest=v;
      else
        {
         //--- a closing deal (or the closing part of a netting reversal) belongs to the opposite side
         int    o=1-side;
         double c=v;
         if(deals[i].dir=="in/out")
           {
            c=MathMin(v,vol[o]);
            rest=v-c;
           }
         if(vol[o]>1e-9)                   // otherwise an exit without a known entry
           {
            move[o]-=dir*px*c;
            prof[o]+=deals[i].profit;
            vol[o]-=c;
            if(vol[o]<=1e-9)
              {
               SW_AddCycle(val,wgt,prof[o],move[o]);
               vol[o]=0;
               move[o]=0;
               prof[o]=0;
              }
           }
        }
      if(rest>1e-9)
        {
         vol[side]+=rest;
         move[side]-=dir*px*rest;
        }
     }
   int n=ArraySize(val);
   if(n==0)
      return(0.0);
//--- weighted median: sort (value, weight) by value
   double srt[][2];
   ArrayResize(srt,n);
   double total=0;
   for(int i=0;i<n;i++)
     {
      srt[i][0]=val[i];
      srt[i][1]=wgt[i];
      total+=wgt[i];
     }
   ArraySort(srt);
   double run=0;
   for(int i=0;i<n;i++)
     {
      run+=srt[i][1];
      if(run>=total/2.0)
         return(srt[i][0]);
     }
   return(srt[n-1][0]);
  }

//+------------------------------------------------------------------+
//| Typical (median) bar spread of the tested period, in price.      |
//| The world's bars carry these spreads, so this is what the tester |
//| charged. 0 = unknown (world deleted, or no spread in its bars).  |
//+------------------------------------------------------------------+
double SW_TypicalSpread(const string symbol,const ENUM_TIMEFRAMES tf,const datetime from,const datetime to)
  {
   double point=SymbolInfoDouble(symbol,SYMBOL_POINT);
   if(point<=0 || to<=from)
      return(0.0);
   int sp[];
   int n=0;
   for(int t=0;t<10;t++)                   // the first request for another symbol may only start loading it
     {
      ResetLastError();
      n=CopySpread(symbol,tf,from,to,sp);
      if(n>0)
         break;
      Sleep(100);
     }
   if(n<=0)
      return(0.0);
   ArraySort(sp);
   return(sp[n/2]*point);
  }

//+------------------------------------------------------------------+
//| Symbols that actually traded in the report (for error messages)  |
//+------------------------------------------------------------------+
string SW_TradedSymbols(const SWDeal &deals[],string &onlySymbol)
  {
   string list[];
   for(int i=0;i<ArraySize(deals);i++)
     {
      if(deals[i].type!="buy" && deals[i].type!="sell")
         continue;
      bool found=false;
      for(int j=0;j<ArraySize(list);j++)
         if(list[j]==deals[i].symbol)
           { found=true; break; }
      if(!found)
        {
         int n=ArraySize(list);
         ArrayResize(list,n+1);
         list[n]=deals[i].symbol;
        }
     }
   onlySymbol=(ArraySize(list)==1 ? list[0] : "");
   string out="";
   for(int j=0;j<ArraySize(list);j++)
      out+=(j>0 ? ", " : "")+list[j];
   return(out);
  }

#endif // SINGLEWORLD_REPORT_MQH
//+------------------------------------------------------------------+
