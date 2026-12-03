//+------------------------------------------------------------------+
//|                                             SingleWorldXlsx.mqh  |
//|  Reads the Deals table from a Strategy Tester report saved as    |
//|  Open XML (.xlsx). An .xlsx is a zip archive of XML parts:       |
//|    zip central directory -> entries -> DEFLATE -> XML -> rows.   |
//|  DEFLATE is decoded by a small RFC 1951 inflater (no DLLs); MT5's |
//|  CryptDecode(CRYPT_ARCH_ZIP) is tried as a fallback.             |
//|  Rows go through the same CSWDealCollector as HTML reports.      |
//+------------------------------------------------------------------+
#ifndef SINGLEWORLD_XLSX_MQH
#define SINGLEWORLD_XLSX_MQH

#include "SingleWorldReport.mqh"

//--- RFC 1951 tables
const int SW_LBASE[29]={3,4,5,6,7,8,9,10,11,13,15,17,19,23,27,31,35,43,51,59,67,83,99,115,131,163,195,227,258};
const int SW_LEXT[29] ={0,0,0,0,0,0,0,0,1,1,1,1,2,2,2,2,3,3,3,3,4,4,4,4,5,5,5,5,0};
const int SW_DBASE[30]={1,2,3,4,5,7,9,13,17,25,33,49,65,97,129,193,257,385,513,769,1025,1537,2049,3073,4097,
                        6145,8193,12289,16385,24577};
const int SW_DEXT[30] ={0,0,0,0,1,1,2,2,3,3,4,4,5,5,6,6,7,7,8,8,9,9,10,10,11,11,12,12,13,13};
const int SW_CLORDER[19]={16,17,18,0,8,7,9,6,10,5,11,4,12,3,13,2,14,1,15};

//+------------------------------------------------------------------+
//| Minimal DEFLATE decoder (structure follows zlib's puff.c)        |
//+------------------------------------------------------------------+
class CSWInflate
  {
private:
   uchar             m_in[];
   int               m_inLen;
   int               m_pos;
   uint              m_bitBuf;
   int               m_bitCnt;
   bool              m_err;
   uchar             m_out[];
   int               m_outLen;
   //--- Huffman tables: literal/length, distance, code-length
   int               m_lCount[16],m_lSym[288];
   int               m_dCount[16],m_dSym[30];
   int               m_cCount[16],m_cSym[19];

   int               Bits(const int need);
   void              Put(const uchar b);
   int               Construct(int &count[],int &symbol[],const int &length[],const int n);
   int               Decode(const int &count[],const int &symbol[]);
   bool              Stored(void);
   bool              Codes(void);
   bool              Fixed(void);
   bool              Dynamic(void);
public:
   bool              Inflate(const uchar &src[],const int start,const int len,const int expected,uchar &dst[]);
  };

//+------------------------------------------------------------------+
int CSWInflate::Bits(const int need)
  {
   if(need<=0)
      return(0);
   uint v=m_bitBuf;
   while(m_bitCnt<need)
     {
      if(m_pos>=m_inLen)
        {
         m_err=true;
         return(0);
        }
      v|=((uint)m_in[m_pos++])<<m_bitCnt;
      m_bitCnt+=8;
     }
   m_bitBuf=(v>>need);
   m_bitCnt-=need;
   return((int)(v&((((uint)1)<<need)-1)));
  }

//+------------------------------------------------------------------+
void CSWInflate::Put(const uchar b)
  {
   if(m_outLen>=ArraySize(m_out))
      ArrayResize(m_out,MathMax(4096,ArraySize(m_out)*2));
   m_out[m_outLen++]=b;
  }

//+------------------------------------------------------------------+
//| Canonical Huffman table from code lengths. <0 = over-subscribed  |
//+------------------------------------------------------------------+
int CSWInflate::Construct(int &count[],int &symbol[],const int &length[],const int n)
  {
   for(int len=0;len<16;len++)
      count[len]=0;
   for(int s=0;s<n;s++)
      count[length[s]]++;
   if(count[0]==n)
      return(0);
   int left=1;
   for(int len=1;len<16;len++)
     {
      left<<=1;
      left-=count[len];
      if(left<0)
         return(left);
     }
   int offs[16];
   offs[1]=0;
   for(int len=1;len<15;len++)
      offs[len+1]=offs[len]+count[len];
   for(int s=0;s<n;s++)
      if(length[s]!=0)
         symbol[offs[length[s]]++]=s;
   return(left);
  }

//+------------------------------------------------------------------+
int CSWInflate::Decode(const int &count[],const int &symbol[])
  {
   int code=0,first=0,index=0;
   for(int len=1;len<16;len++)
     {
      code|=Bits(1);
      if(m_err)
         return(-1);
      int c=count[len];
      if(code-c<first)
         return(symbol[index+(code-first)]);
      index+=c;
      first+=c;
      first<<=1;
      code<<=1;
     }
   return(-10);
  }

//+------------------------------------------------------------------+
bool CSWInflate::Stored(void)
  {
   m_bitBuf=0;
   m_bitCnt=0;
   if(m_pos+4>m_inLen)
      return(false);
   int len =m_in[m_pos]|(m_in[m_pos+1]<<8);
   int nlen=m_in[m_pos+2]|(m_in[m_pos+3]<<8);
   m_pos+=4;
   if(len!=((~nlen)&0xFFFF) || m_pos+len>m_inLen)
      return(false);
   for(int i=0;i<len;i++)
      Put(m_in[m_pos++]);
   return(true);
  }

//+------------------------------------------------------------------+
bool CSWInflate::Codes(void)
  {
   int sym=0;
   do
     {
      sym=Decode(m_lCount,m_lSym);
      if(sym<0)
         return(false);
      if(sym<256)
         Put((uchar)sym);
      else
         if(sym>256)
           {
            sym-=257;
            if(sym>=29)
               return(false);
            int len=SW_LBASE[sym]+Bits(SW_LEXT[sym]);
            int ds=Decode(m_dCount,m_dSym);
            if(ds<0 || ds>=30)
               return(false);
            int dist=SW_DBASE[ds]+Bits(SW_DEXT[ds]);
            if(m_err || dist>m_outLen)
               return(false);
            for(int i=0;i<len;i++)
               Put(m_out[m_outLen-dist]);
           }
      if(m_err)
         return(false);
     }
   while(sym!=256);
   return(true);
  }

//+------------------------------------------------------------------+
bool CSWInflate::Fixed(void)
  {
   int lengths[288];
   for(int s=0;s<144;s++)
      lengths[s]=8;
   for(int s=144;s<256;s++)
      lengths[s]=9;
   for(int s=256;s<280;s++)
      lengths[s]=7;
   for(int s=280;s<288;s++)
      lengths[s]=8;
   Construct(m_lCount,m_lSym,lengths,288);
   int dl[30];
   for(int s=0;s<30;s++)
      dl[s]=5;
   Construct(m_dCount,m_dSym,dl,30);
   return(Codes());
  }

//+------------------------------------------------------------------+
bool CSWInflate::Dynamic(void)
  {
   int nlen =Bits(5)+257;
   int ndist=Bits(5)+1;
   int ncode=Bits(4)+4;
   if(m_err || nlen>286 || ndist>30)
      return(false);
   int cl[19];
   for(int i=0;i<19;i++)
      cl[i]=0;
   for(int i=0;i<ncode;i++)
      cl[SW_CLORDER[i]]=Bits(3);
   if(m_err || Construct(m_cCount,m_cSym,cl,19)!=0)
      return(false);
   int lengths[316];
   for(int i=0;i<316;i++)
      lengths[i]=0;
   int index=0;
   while(index<nlen+ndist)
     {
      int sym=Decode(m_cCount,m_cSym);
      if(sym<0)
         return(false);
      if(sym<16)
         lengths[index++]=sym;
      else
        {
         int len=0,rep=0;
         if(sym==16)
           {
            if(index==0)
               return(false);
            len=lengths[index-1];
            rep=3+Bits(2);
           }
         else
            if(sym==17)
               rep=3+Bits(3);
            else
               rep=11+Bits(7);
         if(m_err || index+rep>nlen+ndist)
            return(false);
         while(rep-->0)
            lengths[index++]=len;
        }
     }
   if(lengths[256]==0)
      return(false);
   int ll[288],dl[30];
   for(int i=0;i<288;i++)
      ll[i]=(i<nlen ? lengths[i] : 0);
   for(int i=0;i<30;i++)
      dl[i]=(i<ndist ? lengths[nlen+i] : 0);
   if(Construct(m_lCount,m_lSym,ll,nlen)<0)
      return(false);
   if(Construct(m_dCount,m_dSym,dl,ndist)<0)
      return(false);
   return(Codes());
  }

//+------------------------------------------------------------------+
bool CSWInflate::Inflate(const uchar &src[],const int start,const int len,const int expected,uchar &dst[])
  {
   ArrayResize(m_in,len);
   ArrayCopy(m_in,src,0,start,len);
   m_inLen=len;
   m_pos=0;
   m_bitBuf=0;
   m_bitCnt=0;
   m_err=false;
   m_outLen=0;
   ArrayResize(m_out,MathMax(expected,4096));
   int last=0;
   do
     {
      last=Bits(1);
      int type=Bits(2);
      if(m_err)
         return(false);
      bool ok=false;
      if(type==0)
         ok=Stored();
      else
         if(type==1)
            ok=Fixed();
         else
            if(type==2)
               ok=Dynamic();
      if(!ok)
         return(false);
     }
   while(last==0);
   ArrayResize(dst,m_outLen);
   if(m_outLen>0)
      ArrayCopy(dst,m_out,0,0,m_outLen);
   return(true);
  }

//+------------------------------------------------------------------+
//| Zip helpers                                                      |
//+------------------------------------------------------------------+
uint SW_U16(const uchar &b[],const int o) { return((uint)b[o]|((uint)b[o+1]<<8)); }
uint SW_U32(const uchar &b[],const int o) { return((uint)b[o]|((uint)b[o+1]<<8)|((uint)b[o+2]<<16)|((uint)b[o+3]<<24)); }

struct SWZipEntry
  {
   string            name;
   int               method;
   int               compSize;
   int               size;
   int               localOffset;
  };

//--- read the central directory. Returns entry count or -1
int SW_ZipEntries(const uchar &b[],SWZipEntry &entries[],string &err)
  {
   ArrayResize(entries,0);
   int n=ArraySize(b);
   int eocd=-1;
   for(int i=n-22;i>=MathMax(0,n-65557);i--)
      if(SW_U32(b,i)==0x06054b50)
        { eocd=i; break; }
   if(eocd<0)
     {
      err="Not a valid .xlsx (zip end record not found).";
      return(-1);
     }
   int count=(int)SW_U16(b,eocd+10);
   int p    =(int)SW_U32(b,eocd+16);
   for(int k=0;k<count;k++)
     {
      if(p+46>n || SW_U32(b,p)!=0x02014b50)
        {
         err="Corrupt .xlsx central directory.";
         return(-1);
        }
      int nameLen=(int)SW_U16(b,p+28),extraLen=(int)SW_U16(b,p+30),commentLen=(int)SW_U16(b,p+32);
      SWZipEntry e;
      e.method     =(int)SW_U16(b,p+10);
      e.compSize   =(int)SW_U32(b,p+20);
      e.size       =(int)SW_U32(b,p+24);
      e.localOffset=(int)SW_U32(b,p+42);
      e.name       =CharArrayToString(b,p+46,nameLen,CP_UTF8);
      int m=ArraySize(entries);
      ArrayResize(entries,m+1);
      entries[m]=e;
      p+=46+nameLen+extraLen+commentLen;
     }
   return(ArraySize(entries));
  }

//--- extract one entry as text
bool SW_ZipReadText(const uchar &b[],const SWZipEntry &e,string &text,string &err)
  {
   int lo=e.localOffset;
   if(lo+30>ArraySize(b) || SW_U32(b,lo)!=0x04034b50)
     {
      err="Corrupt zip entry header: "+e.name;
      return(false);
     }
   int data=lo+30+(int)SW_U16(b,lo+26)+(int)SW_U16(b,lo+28);
   if(data+e.compSize>ArraySize(b))
     {
      err="Truncated zip entry: "+e.name;
      return(false);
     }
   uchar out[];
   if(e.method==0)
     {
      ArrayResize(out,e.compSize);
      ArrayCopy(out,b,0,data,e.compSize);
     }
   else
      if(e.method==8)
        {
         CSWInflate inf;
         if(!inf.Inflate(b,data,e.compSize,e.size,out))
           {
            //--- fallback: terminal's own decoder for raw deflate
            uchar raw[];
            uchar key[]={1,0,0,0};
            ArrayResize(raw,e.compSize);
            ArrayCopy(raw,b,0,data,e.compSize);
            if(CryptDecode(CRYPT_ARCH_ZIP,raw,key,out)<=0)
              {
               err="Could not decompress "+e.name;
               return(false);
              }
           }
        }
      else
        {
         err=StringFormat("Unsupported zip compression method %d in %s",e.method,e.name);
         return(false);
        }
//--- MT5 writes the XML parts as UTF-16LE with a BOM (FF FE). Decoding them as UTF-8 stops at the first zero
//    byte, which leaves an empty sheet ("No Deals table found").
   int n=ArraySize(out);
   if(n>=2 && out[0]==0xFF && out[1]==0xFE)
      text=SW_Utf16ToString(out,2,n);
   else
      if(n>=3 && out[0]==0xEF && out[1]==0xBB && out[2]==0xBF)
         text=CharArrayToString(out,3,n-3,CP_UTF8);
      else
        {
         //--- no BOM: UTF-16LE shows up as zero bytes at odd offsets
         int probe=MathMin(n,2000),zeros=0;
         for(int i=1;i<probe;i+=2)
            if(out[i]==0)
               zeros++;
         text=(zeros>probe/4 ? SW_Utf16ToString(out,0,n) : CharArrayToString(out,0,n,CP_UTF8));
        }
   return(true);
  }

//+------------------------------------------------------------------+
//| XML helpers                                                      |
//+------------------------------------------------------------------+
//--- find "<tag" followed by '>', ' ', '/' (so "<c" does not match "<cols")
int SW_FindTag(const string &s,const string tag,const int from,const int limit)
  {
   int p=from;
   int tl=StringLen(tag);
   while(true)
     {
      p=StringFind(s,tag,p);
      if(p<0 || (limit>=0 && p>=limit))
         return(-1);
      ushort ch=StringGetCharacter(s,p+tl);
      if(ch=='>' || ch==' ' || ch=='/' || ch=='\t' || ch=='\r' || ch=='\n')
         return(p);
      p+=tl;
     }
  }

string SW_Attr(const string tag,const string name)
  {
   int p=StringFind(tag," "+name+"=\"");
   if(p<0)
      return("");
   p+=StringLen(name)+3;
   int q=StringFind(tag,"\"",p);
   return(q>p ? StringSubstr(tag,p,q-p) : "");
  }

//--- concatenated text of all <t>..</t> inside [from, to)
string SW_AllT(const string &s,const int from,const int to)
  {
   string out="";
   int p=from;
   while(true)
     {
      int t=SW_FindTag(s,"<t",p,to);
      if(t<0)
         break;
      int gt=StringFind(s,">",t);
      if(gt<0 || gt>=to)
         break;
      if(StringGetCharacter(s,gt-1)=='/')
        { p=gt+1; continue; }
      int e=StringFind(s,"</t>",gt);
      if(e<0 || e>to)
         break;
      out+=StringSubstr(s,gt+1,e-gt-1);
      p=e+4;
     }
   return(SW_CellText(out));
  }

//--- "AB12" -> 27 (0-based column)
int SW_ColIndex(const string ref)
  {
   int idx=0;
   for(int i=0;i<StringLen(ref);i++)
     {
      ushort ch=StringGetCharacter(ref,i);
      if(ch>='A' && ch<='Z')
         idx=idx*26+(ch-'A'+1);
      else
         if(ch>='a' && ch<='z')
            idx=idx*26+(ch-'a'+1);
         else
            break;
     }
   return(idx-1);
  }

//+------------------------------------------------------------------+
//| Shared strings table                                             |
//+------------------------------------------------------------------+
void SW_ParseSharedStrings(const string &xml,string &ss[])
  {
   ArrayResize(ss,0);
   int len=StringLen(xml);
   int p=0;
   while(p<len)
     {
      int si=SW_FindTag(xml,"<si",p,-1);
      if(si<0)
         break;
      int e=StringFind(xml,"</si>",si);
      if(e<0)
         e=len;
      int n=ArraySize(ss);
      ArrayResize(ss,n+1,1024);
      ss[n]=SW_AllT(xml,si,e);
      p=e+5;
     }
  }

//+------------------------------------------------------------------+
//| One worksheet -> rows -> collector                               |
//+------------------------------------------------------------------+
void SW_ParseSheet(const string &xml,const string &ss[],CSWDealCollector &col)
  {
   int len=StringLen(xml);
   int p=0;
   while(p<len)
     {
      int r=SW_FindTag(xml,"<row",p,-1);
      if(r<0)
         break;
      int rgt=StringFind(xml,">",r);
      if(rgt<0)
         break;
      if(StringGetCharacter(xml,rgt-1)=='/')   // empty row <row .../>
        { p=rgt+1; continue; }
      int re=StringFind(xml,"</row>",rgt);
      if(re<0)
         re=len;
      string cells[];
      int nc=0;
      int c=rgt;
      while(true)
        {
         c=SW_FindTag(xml,"<c",c,re);
         if(c<0)
            break;
         int cgt=StringFind(xml,">",c);
         if(cgt<0 || cgt>re)
            break;
         string tag=StringSubstr(xml,c,cgt-c+1);
         int col_i=SW_ColIndex(SW_Attr(tag,"r"));
         if(col_i<0)
            col_i=nc;
         string val="";
         int next=cgt+1;
         if(StringGetCharacter(xml,cgt-1)!='/')
           {
            int ce=StringFind(xml,"</c>",cgt);
            if(ce<0 || ce>re)
               ce=re;
            string typ=SW_Attr(tag,"t");
            if(typ=="inlineStr")
               val=SW_AllT(xml,cgt,ce);
            else
              {
               int v=StringFind(xml,"<v>",cgt);
               if(v>=0 && v<ce)
                 {
                  int ve=StringFind(xml,"</v>",v);
                  if(ve>v && ve<=ce)
                     val=SW_CellText(StringSubstr(xml,v+3,ve-v-3));
                 }
               if(typ=="s")
                 {
                  int k=(int)StringToInteger(val);
                  val=(k>=0 && k<ArraySize(ss) ? ss[k] : "");
                 }
              }
            next=ce+4;
           }
         if(col_i<256)
           {
            while(nc<=col_i)
              {
               ArrayResize(cells,nc+1);
               cells[nc++]="";
              }
            cells[col_i]=val;
           }
         c=next;
        }
      col.AddRow(cells,nc);
      p=re+6;
     }
  }

//+------------------------------------------------------------------+
//| Public: deals from an .xlsx tester report (MQL5/Files, then      |
//| Common/Files). Returns number of deals, -1 on error.             |
//+------------------------------------------------------------------+
int SW_ReadXlsxDeals(const string fileName,SWDeal &deals[],string &where,string &err,string &warn,string &expert,
                     double &eqDD)
  {
   ArrayResize(deals,0);
   expert="";
   eqDD=-1.0;
   where="";
   err="";
   warn="";
   uchar b[];
   bool found=false;
   for(int pass=0;pass<2 && !found;pass++)
     {
      int flags=FILE_READ|FILE_BIN|FILE_SHARE_READ;
      if(pass==1)
         flags|=FILE_COMMON;
      int h=FileOpen(fileName,flags);
      if(h==INVALID_HANDLE)
         continue;
      int sz=(int)FileSize(h);
      if(sz>0)
         FileReadArray(h,b,0,sz);
      FileClose(h);
      where=(pass==1 ? "Common\\Files\\" : "MQL5\\Files\\")+fileName;
      found=true;
     }
   if(!found)
     {
      err="'"+fileName+"' not found in MQL5\\Files or Common\\Files.";
      return(-1);
     }
   if(ArraySize(b)<4 || b[0]!='P' || b[1]!='K')
     {
      err=where+" is not an .xlsx file. Save the report as Open XML (.xlsx).";
      return(-1);
     }
   SWZipEntry ent[];
   if(SW_ZipEntries(b,ent,err)<0)
      return(-1);

//--- shared strings first (cells reference them by index)
   string ss[];
   for(int i=0;i<ArraySize(ent);i++)
      if(ent[i].name=="xl/sharedStrings.xml")
        {
         string xml;
         if(!SW_ZipReadText(b,ent[i],xml,err))
            return(-1);
         SW_ParseSharedStrings(xml,ss);
         break;
        }
//--- every worksheet, in sheet-number order
   CSWDealCollector col;
   int sheets=0;
   for(int num=1;num<=64;num++)
     {
      string want="xl/worksheets/sheet"+IntegerToString(num)+".xml";
      for(int i=0;i<ArraySize(ent);i++)
         if(ent[i].name==want)
           {
            string xml;
            if(!SW_ZipReadText(b,ent[i],xml,err))
               return(-1);
            SW_ParseSheet(xml,ss,col);
            sheets++;
           }
     }
   if(sheets==0)
     {
      err="No worksheets found inside "+where+".";
      return(-1);
     }
   int n=col.Finish(err,warn);
   expert=col.expert;
   eqDD=col.eqDD;
   if(n>0)
     {
      ArrayResize(deals,n);
      for(int i=0;i<n;i++)
         deals[i]=col.deals[i];
     }
   return(n);
  }

#endif // SINGLEWORLD_XLSX_MQH
//+------------------------------------------------------------------+
