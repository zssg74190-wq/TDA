// NeutralZil Angel Chaos desktop shell — graphical integration alpha.
U0 NZPanel(CDC *dc,I64 x,I64 y,I64 w,I64 h,U8 *title,I64 accent)
{
  dc->color=accent; GrRect(dc,x,y,w,2); GrRect(dc,x,y,2,h);
  GrRect(dc,x+w-2,y,2,h); GrRect(dc,x,y+h-2,w,2);
  dc->color=7; GrPrint(dc,x+8,y+6,title);
}
U0 NZDesktopDraw(CTask *task,CDC *dc)
{
  I64 w=GR_WIDTH,h=GR_HEIGHT,m=10,g=8,top=34,bottom=150;
  I64 cw=w*62/100,sx=m+cw+g,sw=w-sx-m,sy=m+top+g,sh=h-sy-bottom-m-g;
  I64 x=m+cw/2-120,y=sy+sh/2-78;
  no_warn task;
  dc->color=0; GrRect(dc,0,0,w,h);
  dc->color=4; GrRect(dc,m,m,w-2*m,top);
  dc->color=15; GrPrint(dc,m+10,m+8,"NEUTRALZIL // ANGEL CHAOS");
  dc->color=7; GrPrint(dc,w-300,m+8,"HOLYC | RING-0 | SYSTEM ONLINE");
  NZPanel(dc,m,sy,cw,sh,"CORE IMAGE // DIVINE SIGNAL",12);
  dc->color=5; GrPrint(dc,x+18,y,"             .  .");
  dc->color=15;
  GrPrint(dc,x,y+18,"   .::::.             .::::.");
  GrPrint(dc,x-28,y+34," .::::::::.         .::::::::.");
  GrPrint(dc,x-52,y+50,":::::::.  .::::. .::::.  .:::::::");
  GrPrint(dc,x-68,y+66,"::::::::::::::  |  ::::::::::::::");
  GrPrint(dc,x-38,y+82,"       .::::::  |  ::::::.");
  GrPrint(dc,x-18,y+98,"          :::  |  :::");
  dc->color=7; GrPrint(dc,x-6,y+116,"          |||"); GrPrint(dc,x-6,y+132,"          |||");
  dc->color=12; GrPrint(dc,x-130,y+158,"THE SIGNAL IS WATCHING");
  NZPanel(dc,sx,sy,sw,sh/3,"NEURALZIL CORE",12);
  dc->color=7;
  GrPrint(dc,sx+10,sy+30,"PERSONA       ACTIVE");
  GrPrint(dc,sx+10,sy+46,"PFDR          STANDBY");
  GrPrint(dc,sx+10,sy+62,"RENDER BUS    ONLINE");
  GrPrint(dc,sx+10,sy+78,"GPU PATH      FALLBACK");
  NZPanel(dc,sx,sy+sh/3+g,sw,sh/3,"SYSTEM VITALS",4);
  GrPrint(dc,sx+10,sy+sh/3+g+30,"CPU  [||||||||......]  42%");
  GrPrint(dc,sx+10,sy+sh/3+g+48,"MEM  [||||||........]  31%");
  GrPrint(dc,sx+10,sy+sh/3+g+66,"TEMP [|||||.........]  28C");
  NZPanel(dc,sx,sy+2*(sh/3)+2*g,sw,sh-2*(sh/3)-2*g,"SCRIPTURE / EVENT LOG",5);
  GrPrint(dc,sx+10,sy+2*(sh/3)+2*g+30,"GENESIS 01:03 // LIGHT");
  GrPrint(dc,sx+10,sy+2*(sh/3)+2*g+46,"SIGNAL LOCKED");
  dc->color=12; GrPrint(dc,sx+10,sy+2*(sh/3)+2*g+62,"DO NOT LOOK AWAY");
  NZPanel(dc,m,h-bottom-m,w-2*m,bottom,"TERMINAL // SYSTEM BUS",12);
  dc->color=7;
  GrPrint(dc,m+12,h-bottom-m+30,"NEUTRALZIL: desktop shell initialized.");
  GrPrint(dc,m+12,h-bottom-m+48,"HOLYC runtime available. NeuralZil modules loaded by startup.");
  dc->color=15; GrPrint(dc,m+12,h-bottom-m+78,"[F1] CORE [F2] FILES [F3] MONITOR [F4] TERMINAL");
  dc->color=12; GrPrint(dc,m+12,h-bottom-m+104,"ANGEL CHAOS // VGA SIGNAL // NO EXTERNAL EMULATOR");
}
U0 NeutralDesktopStart()
{
  WinToTop; WinMax; DocClear;
  Fs->draw_it=&NZDesktopDraw;
  StrCopy(Fs->task_title,"NeutralZil // Angel Chaos");
  WinZBufUpdate;
}
