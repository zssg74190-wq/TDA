// NeuralStart.HC - project entry point.
// Run from the NeuralZeal directory:  Cd("C:/NeuralZeal"); Load("NeuralStart.HC");
// Load order is significant: Compat first, PFDR before users, driver files in dependency order.

Load("Compat.HH");
Load("Kernel/PFDR.HC");
Load("Kernel/PFDRTest.HC");
Load("Neural/Raster.HC");
Load("Neural/NeuralMat.HC");
Load("Neural/NMTrain.HC");
Load("Neural/Temporal.HC");
Load("Neural/Pipeline.HC");
Load("Neural/NeuralTest.HC");
Load("Persona/Persona.HC");
Load("Persona/Narrative.HC");
Load("Persona/PersonaTest.HC");
Load("Driver/XePCI.HC");
Load("Driver/XeMMIO.HC");
Load("Driver/XeDMA.HC");
Load("Driver/XeRing.HC");
Load("Driver/XeIRQ.HC");
Load("Driver/XeGuC.HC");
Load("Driver/XeDisplay.HC");
Load("Driver/Xe.HC");
Load("Driver/XeTest.HC");

// Configure PFDR fallback ownership: one fallback per op type.
public U0 NeuralInit()
{
  PFDrInit();
  PFDrConfig(PFDR_OP_GPU_COMMIT,  "GPU_COMMIT",  0.6,  0.2, 2, 2000, &NZPresentFallback);
  PFDrConfig(PFDR_OP_JIT_COMPILE, "JIT_COMPILE", 0.6,  0.25, 1, 2000, &NZNeuralFallback);
  PFDrConfig(PFDR_OP_DMA_XFER,    "DMA_XFER",    0.6,  0.25, 2, 2000, NULL); // XeDmaInit re-wires
  PFDrConfig(PFDR_OP_VFS_IO,      "VFS_IO",      0.7,  0.3, 1, 3000, NULL);
  PFDrConfig(PFDR_OP_IRQ_HANDLE,  "IRQ_HANDLE",  0.7,  0.3, 1, 3000, NULL); // XeIrqPfdrConfig re-wires
  PFDrConfig(PFDR_OP_MEM_ALLOC,   "MEM_ALLOC",   0.8,  0.4, 1, 1000, NULL);
  PFDrConfig(PFDR_OP_IPC_MSG,     "IPC_MSG",     0.7,  0.3, 2, 1000, NULL);
  PFDrConfig(PFDR_OP_BLK_IO,      "BLK_IO",      0.7,  0.3, 2, 3000, NULL);
  NMInit(0xBEEF);
  NZTemporalInit();
  XeInit(); // real hardware; graceful CPU-only fallback if absent/staged
}

// Full demo: persona narrative drives the render stack for `frames` ticks.
public U0 NeuralDemo(I64 frames)
{
  NZPersona p;
  NZFrameDesc fd;
  RenderImpulse *imp;
  I64 t;
  NZPersonaInit(&p, "Vera", 0xABCD, 0.8, 0.7, 0.3, 0.3);
  NTBuildScene();
  NMemSet(&fd, 0, sizeof(fd));
  for (t = 0; t < frames; t++)
  {
    NZNarrativeTick(&p, t);
    NZPersonaTick(&p);
    imp = p.impulse_valid ? &p.impulse : NULL;
    NMemCpy(&fd.prev_mvp, &fd.mvp, sizeof(F64) * 16);
    NTCamera(&fd, t * 0.01);
    fd.frame_no = t;
    fd.seed = 0x5EED + t;
    NZPipelineFrame(&fd, nt_verts, nt_nverts, nt_tris, nt_ntris, imp);
    if (p.impulse_valid)
      Print("tick %d: OUTBURST -> mv=%.2f deform=%.2f disocc=%.2f\n",
            t, p.impulse.mv_impulse, p.impulse.deform_amp, p.impulse.disocclusion_hint);
    if (t % 60 == 0) NZPersonaPrint(&p);
  }
}

public U0 NeuralRunAll()
{
  F64 loss;
  Print("=== NeuralZeal: full system run (real machine target) ===\n");
  PFDrSelfTest();          // 1. kernel protection
  XePciSelfTest();         // 2. live Arc discovery
  NeuralInit();            // 3. configure + driver bring-up
  loss = NMTrain(500);     // 4. in-OS material training (HolyC SGD, no Python)
  Print("NMTrain loss after 500 steps: %.5f\n", loss);
  NeuralSelfTest();        // 5. render pipeline checks
  PersonaSelfTest();       // 6. persona determinism + behavior sanity
  NeuralDemo(240);         // 7. narrative-driven demo with destructive impulses
  PFDrDump();
  Print("=== done ===\n");
}

// Loading this file defines the NeuralZil entry points without auto-running tests.
// Start the subsystem with NeuralInit(); run diagnostics/demo with NeuralRunAll();
