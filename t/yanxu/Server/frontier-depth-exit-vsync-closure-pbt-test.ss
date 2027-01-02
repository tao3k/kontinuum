;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/t/yanxu/Server/frontier-depth-exit-vsync-closure-pbt-test
;;; Feature:   Declarative `Std.Testing` Property-Based, Complexity (`O(1)`),
;;;            and Benchmark Suite verifying Nine-Engine Still-Slab Frontier
;;;            Margin-Certified Depth-Adaptive Early-Exit, SEV/ESJS/SRT Cross-
;;;            Engine Epoch Fencing, Lock-Safe Yield-Outside-Mutex VSync Guard,
;;;            Strict Signed/Finite Orchestrator Bounds, and Live Layer-Slice &
;;;            Bridge Telemetry Closure.

(import :std/test
        (only-in :clan/poo/object .o .@ .call)
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/pipelines/objects
        :tao3k/kontinuum/std/algorithms/margin-certified-depth-exit
        :tao3k/kontinuum/runtime/epistemic-collapse/features/epistemic-orchestrator/engine
        :tao3k/kontinuum/runtime/residency/features/frontier-governance/types
        :tao3k/kontinuum/runtime/residency/features/frontier-governance/objects
        (prefix-in :tao3k/kontinuum/runtime/residency/features/frontier-governance/interface fg-feat.)
        :tao3k/kontinuum/runtime/residency/features/epistemic-coupling/types
        :tao3k/kontinuum/runtime/residency/features/epistemic-coupling/objects
        (prefix-in :tao3k/kontinuum/runtime/residency/features/epistemic-coupling/interface eb-feat.)
        :tao3k/kontinuum/runtime/evolution/features/probationary-distiller/types
        :tao3k/kontinuum/runtime/evolution/features/probationary-distiller/distiller
        :tao3k/kontinuum/runtime/evolution/features/probationary-distiller/objects
        (prefix-in :tao3k/kontinuum/runtime/evolution/features/probationary-distiller/interface pd-feat.)
        :tao3k/kontinuum/runtime/residency/features/frontier-governance/coordinator
        :tao3k/kontinuum/runtime/residency/features/frontier-governance/vsync-guard
        :tao3k/kontinuum/runtime/residency/features/frontier-governance/stratum-exit
        :tao3k/kontinuum/runtime/residency/features/epistemic-coupling/coupling
        :tao3k/kontinuum/runtime/residency/features/layer-stream-coherency/layer-slice-continuation
        :tao3k/kontinuum/runtime/residency/features/epistemic-serving/serving)

(export frontier-depth-exit-vsync-closure-spec-test
        frontier-depth-exit-vsync-closure-pbt-test)

(def (%make-logits-pairs (n-layers : :fixnum) (z1 : :fixnum) (z2 : :fixnum)) => :s64vector
  (let ((v (make-s64vector (fx* n-layers 2) 0)))
    (let lp ((i 0))
      (when (fx< i n-layers)
        (s64vector-set! v (fx* i 2) z1)
        (s64vector-set! v (fx+ (fx* i 2) 1) z2)
        (lp (fx+ i 1))))
    v))

(def (%make-uniform-s64 (n : :fixnum) (val : :fixnum)) => :s64vector
  (make-s64vector n val))

(define-algorithm-spec FrontierDepthExitVsyncClosureSpec. [AlgorithmVerificationSpec.]
  (engine: FrontierGovernanceEngine.)
  (feature: 'epistemic-frontier-governance)
  (properties
    (property "nine-engine-frontier-and-mcde-still-slab-certified" (spec)
      (trials: 16)
      (seed: 20260501)
      ((layer   (gen-fixnum-range 16 31))
       (bad-lyr (gen-fixnum-range 1 15))
       (neg-chk (gen-fixnum-range -50 -1))
       (motif   (gen-fixnum-range 10 200)))
      (let ((coord (frontier-governance-create 16 128 #b0111 #b1111)))
        (let-values (((ok-early st-early sl-early sb-early)
                      (frontier-certify-depth-exit-slab! coord layer 5000 100 15 1200 -1))
                     ((ok-rec st-rec _slr _sbr)
                      (frontier-certify-depth-exit-slab! coord bad-lyr 5000 100 15 1200 -1))
                     ((ok-neg st-neg _sln _sbn)
                      (frontier-certify-depth-exit-slab! coord layer 5000 100 neg-chk 1200 -1))
                     ((ok-zero st-zero _slz _sbz)
                      (frontier-certify-depth-exit-slab! coord layer 5000 100 15 0 -1)))
          (frontier-refute-and-quarantine! coord motif #t #t #t #t)
          (let-values (((ok-ref st-ref _slm _sbm)
                        (frontier-certify-depth-exit-slab! coord layer 5000 100 15 1200 motif)))
            (let ((tel (frontier-governance-telemetry coord)))
              (and (fx= (.@ FrontierGovernanceEngine. backed-engines) 9)
                   (frontier-governance-all-engines-safe? coord)
                   ok-early
                   (eq? st-early 'certified-early-exit)
                   (fx= sl-early (fx- 32 layer))
                   (fx> sb-early 0)
                   (not ok-rec)
                   (eq? st-rec 'rejected-recurrent-barrier)
                   (not ok-neg)
                   (eq? st-neg 'reject-invalid-budget)
                   (not ok-zero)
                   (eq? st-zero 'reject-invalid-budget)
                   (not ok-ref)
                   (eq? st-ref 'reject-refuted-motif)
                   (fx>= (cdr (assq 'mcde-saved-layers tel)) (fx- 32 layer))
                   (cdr (assq 'mcde-safe? tel))))))))

    (property "sev-gated-depth-exit-and-online-calibration-fenced" (spec)
      (trials: 12)
      (seed: 20260502)
      ((layer (gen-fixnum-range 16 30)))
      (let* ((coord (frontier-governance-create 16 128 #b0111 #b1111))
             (ep0   (frontier-mcde-profile-epoch coord))
             (lip-v (%make-uniform-s64 32 40))
             (rec-v (%make-uniform-s64 32 0)))
        (s64vector-set! rec-v 15 1)
        (let-values (((ok-sev0 st-sev0 sl0 _sb0)
                      (frontier-certify-depth-exit-via-sev! coord 0 layer 5000 100 15 1200))
                     ((ok-sev7 _st7 _sl7 _sb7)
                      (frontier-certify-depth-exit-via-sev! coord 7 layer 5000 100 15 1200))
                     ((ok-cal st-cal ep1)
                      (frontier-calibrate-depth-profile! coord lip-v rec-v)))
          (let ((closed-first? (frontier-governance-close! coord))
                (closed-second? (frontier-governance-close! coord)))
            (let-values (((ok-cal2 st-cal2 ep2)
                          (frontier-calibrate-depth-profile! coord lip-v rec-v))
                         ((ok-post st-post _slp _sbp)
                          (frontier-certify-depth-exit-via-sev! coord 0 layer 5000 100 15 1200)))
              (and ok-sev0
                   (eq? st-sev0 'certified-early-exit)
                   (fx= sl0 (fx- 32 layer))
                   (not ok-sev7)
                   ok-cal
                   (eq? st-cal 'calibrated)
                   (fx= ep1 (fx+ ep0 1))
                   closed-first?
                   (not closed-second?)
                   (not ok-cal2)
                   (eq? st-cal2 'reject-closed)
                   (fx= ep2 ep1)
                   (not ok-post)
                   (eq? st-post 'reject-closed)))))))

    (property "triple-epoch-silicon-fusion-and-dual-epoch-residual-fenced" (spec)
      (trials: 12)
      (seed: 20260503)
      ((start-l (gen-fixnum-range 18 28)))
      (let* ((coord  (frontier-governance-create 16 128 #b0111 #b1111))
             (scales (s64vector 2 3))
             (biases (s64vector 1 4))
             (logits (%make-logits-pairs 32 5000 100))
             (tile   (make-s64vector 16 5))
             (raw-v  (make-s64vector 64 10))
             (res-v  (make-s64vector 64 10)))
        (let-values (((cert-ok? _cert-st kslot _cg _cr _cgg)
                      (frontier-certify-silicon-kernel!
                        coord scales biases 2 6 7 16 0 4 4 4 300 16 #f #t #f)))
          (let ((gep (frontier-graph-epoch coord))
                (rep (frontier-rewind-epoch coord)))
            (let-values (((f-ok f-st f-lyr f-sb)
                          (frontier-depth-exit-and-fuse-silicon!
                            coord kslot logits start-l 15 1200 tile))
                         ((r-ok r-st r-lyr _r-sb)
                          (frontier-depth-exit-and-pack-residual!
                            coord gep rep logits start-l 15 1200 raw-v res-v)))
              (frontier-fence-rewind-epoch! coord)
              (let-values (((f-stale-ok f-stale-st _fl _fs)
                            (frontier-depth-exit-and-fuse-silicon!
                              coord kslot logits start-l 15 1200 tile))
                           ((r-stale-ok r-stale-st _rl _rs)
                            (frontier-depth-exit-and-pack-residual!
                              coord gep rep logits start-l 15 1200 raw-v res-v)))
                (and cert-ok?
                     f-ok
                     (eq? f-st 'fused-prefix-early-exit)
                     (fx= f-lyr start-l)
                     (fx> f-sb 0)
                     r-ok
                     (eq? r-st 'early-exit-residual-packed)
                     (fx= r-lyr start-l)
                     (not f-stale-ok)
                     (eq? f-stale-st 'reject-stale-silicon-fence)
                     (not r-stale-ok)
                     (eq? r-stale-st 'reject-stale-residual-epoch))))))))

    (property "vsync-guard-yield-outside-lock-and-close-freeze" (spec)
      (trials: 16)
      (seed: 20260504)
      ((req-us (gen-fixnum-range 800 1500))
       (neg-fg (gen-fixnum-range -10 -1)))
      (let* ((g   (vsync-pre-wave-guard-create))
             (ep1 (vsync-pre-wave-begin-frame! g neg-fg -2)))
        (let-values (((ok1 g1 y1 na1) (vsync-pre-wave-admit! g req-us 2500 #t))
                     ((ok2 g2 _y2 _n2) (vsync-pre-wave-admit! g 1500 1200 #t)))
          (let* ((tel1 (vsync-pre-wave-telemetry g))
                 (c1   (vsync-pre-wave-close! g))
                 (c2   (vsync-pre-wave-close! g))
                 (ep2  (vsync-pre-wave-begin-frame! g 0 0)))
            (let-values (((ok-post g-post _yp _nap)
                          (vsync-pre-wave-admit! g 1200 1200 #t)))
              (and (fx>= ep1 1)
                   ok1 (fx= g1 req-us) y1 na1
                   ok2 (fx= g2 1500)
                   (cdr (assq 'yield-outside-lock? tel1))
                   (fx>= (cdr (assq 'ui-headroom-us tel1)) 5333)
                   c1 (not c2)
                   (vsync-pre-wave-closed? g)
                   (fx= ep2 ep1)
                   (not ok-post) (fx= g-post 0)))))))

    (property "orchestrator-and-stratum-signed-and-finite-bounds" (spec)
      (trials: 16)
      (seed: 20260505)
      ((neg-chk (gen-fixnum-range -50 -1))
       (neg-slc (gen-fixnum-range -200 0))
       (motif   (gen-fixnum-range 50 150)))
      (let ((coord (frontier-governance-create 16 128 #b0111 #b1111)))
        (frontier-refute-and-quarantine! coord motif #t #t #t #t)
        (let ((ok-valid  (margin-certified-depth-exit-admissible? 24 32 10.0 2.0 1.0 #t 16 0 15 1200))
              (bad-chk   (margin-certified-depth-exit-admissible? 24 32 10.0 2.0 1.0 #t 16 0 neg-chk 1200))
              (bad-slc   (margin-certified-depth-exit-admissible? 24 32 10.0 2.0 1.0 #t 16 0 15 neg-slc))
              (bad-remn  (margin-certified-depth-exit-admissible? 24 32 10.0 2.0 -1.0 #t 16 0 15 1200))
              (bad-nan   (margin-certified-depth-exit-admissible? 24 32 +nan.0 2.0 1.0 #t 16 0 15 1200))
              (bad-inf   (margin-certified-depth-exit-admissible? 24 32 10.0 2.0 +inf.0 #t 16 0 15 1200))
              (bad-motif (stratum-margin-certified-early-exit? 24 32 10.0 2.0 1.0 #t 16 15 1200 coord motif))
              (ok-layer  (layer-slice-certify-early-exit? 24 32 10.0 2.0 1.0 #t 16 15 1200 coord 5)))
          (frontier-governance-close! coord)
          (let ((bad-closed (layer-slice-certify-early-exit? 24 32 10.0 2.0 1.0 #t 16 15 1200 coord 5)))
            (and ok-valid
                 (not bad-chk)
                 (not bad-slc)
                 (not bad-remn)
                 (not bad-nan)
                 (not bad-inf)
                 (not bad-motif)
                 ok-layer
                 (not bad-closed)))))))

  (complexity
    (law "wait-free-mcde-and-vsync-telemetry-O1" (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (n)
        (let ((coord (frontier-governance-create 16 128 #b0111 #b1111))
              (g     (vsync-pre-wave-guard-create)))
          (let lp ((i 0))
            (when (fx< i n)
              (frontier-refute-and-quarantine! coord (fx+ 100 (fxmodulo i 200)) #t #t #t #t)
              (lp (fx+ i 1))))
          (cons coord g)))
      (op: (st _n)
        (let ((coord (car st))
              (g     (cdr st)))
          (let lp ((k 0) (acc 0))
            (if (fx>= k 200)
              acc
              (lp (fx+ k 1)
                  (fx+ acc
                       (frontier-mcde-profile-epoch coord)
                       (vsync-pre-wave-ui-headroom-us g)))))))))

  (benchmarks
    (benchmark "mcde-slab-certify-and-vsync-admit-hot" (spec)
      (iters: 500)
      (warmup: 50)
      (samples: 5)
      (setup: ()
        (let ((coord (frontier-governance-create 16 128 #b0111 #b1111))
              (g     (vsync-pre-wave-guard-create)))
          (vsync-pre-wave-begin-frame! g 0 0)
          (cons coord g)))
      (op: (st)
        (let ((coord (car st))
              (g     (cdr st)))
          (vsync-pre-wave-begin-frame! g 0 0)
          (let-values (((_ok1 _g1 _y1 _na1) (vsync-pre-wave-admit! g 1200 1200 #t))
                       ((ok2 _st2 sl2 _sb2) (frontier-certify-depth-exit-slab! coord 24 5000 100 15 1200 -1)))
            (if ok2 sl2 0)))))))

(define-algorithm-test-suite frontier-depth-exit-vsync-closure-spec-test
  "Nine-Engine Frontier Depth-Exit & VSync Closure Spec"
  FrontierDepthExitVsyncClosureSpec.)

(def frontier-depth-exit-vsync-closure-pbt-test
  (test-suite "Nine-Engine Frontier Depth-Exit & Yield-Outside-Lock VSync Closure"
    (test-case "Live bridge and layer-slice telemetry surface all nine engines and VSync"
      (let* ((br   (epistemic-bridge-create))
             (fg   (epistemic-bridge-frontier br)))
        (let-values (((ok-ls st-ls sl-ls sb-ls)
                      (layer-slice-certify-mcde-early-exit! 24 5000 100 15 1200 fg -1)))
          (let ((m-live (epistemic-metrics-payload br))
                (m-ls   (layer-slice-continuation-metrics)))
            (check ok-ls => #t)
            (check st-ls => 'certified-early-exit)
            (check sl-ls => 8)
            (check (fx> sb-ls 0) => #t)
            (check (hash-ref m-live "frontier_all_engines_safe" #f) => #t)
            (check (fx>= (hash-ref m-live "frontier_mcde_profile_epoch" 0) 1) => #t)
            (check (fx>= (hash-ref m-live "frontier_mcde_early_exits" 0) 1) => #t)
            (check (fx>= (hash-ref m-live "frontier_mcde_saved_layers" 0) 8) => #t)
            (check (fx>  (hash-ref m-live "frontier_mcde_saved_bytes" 0) 0) => #t)
            (check (fx>= (hash-ref m-live "vsync_ui_headroom_us" 0) 5333) => #t)
            (check (hash-ref m-live "vsync_closed" #t) => #f)
            (check (fx>= (hash-ref m-ls "stratum_saved_layers" 0) 8) => #t)
            (check (hash-ref m-ls "mcde_safe" #f) => #t)))))

    (test-case "StratumMarginExitStage respects frontier closed & motif fences"
      (let* ((coord (frontier-governance-create 16 128 #b0111 #b1111))
             (r1    (.call EpistemicServingPipeline. run
                      (list (cons 'ui-headroom-us 8333)
                            (cons 'est-slice-us 1200)
                            (cons 'layer 24)
                            (cons 'total-layers 32)
                            (cons 'top1-logit 12.0)
                            (cons 'top2-logit 2.0)
                            (cons 'rem-bound 1.0)
                            (cons 'recurrent? #t)
                            (cons 'recurrent-sync-layer 16)
                            (cons 'frontier coord)
                            (cons 'motif-key 11)))))
        (check (pipeline-outcome-status r1) => 'completed)
        (check (cdr (assq 'stratum-early-exit? (pipeline-outcome-value r1))) => #t)
        (frontier-refute-and-quarantine! coord 11 #t #t #t #t)
        (let ((r2 (.call EpistemicServingPipeline. run
                    (list (cons 'ui-headroom-us 8333)
                          (cons 'est-slice-us 1200)
                          (cons 'layer 24)
                          (cons 'total-layers 32)
                          (cons 'top1-logit 12.0)
                          (cons 'top2-logit 2.0)
                          (cons 'rem-bound 1.0)
                          (cons 'recurrent? #t)
                          (cons 'recurrent-sync-layer 16)
                          (cons 'frontier coord)
                          (cons 'motif-key 11)))))
          (check (cdr (assq 'stratum-early-exit? (pipeline-outcome-value r2))) => #f))
        (frontier-governance-close! coord)
        (let ((r3 (.call EpistemicServingPipeline. run
                    (list (cons 'ui-headroom-us 8333)
                          (cons 'est-slice-us 1200)
                          (cons 'layer 24)
                          (cons 'total-layers 32)
                          (cons 'top1-logit 12.0)
                          (cons 'top2-logit 2.0)
                          (cons 'rem-bound 1.0)
                          (cons 'recurrent? #t)
                          (cons 'recurrent-sync-layer 16)
                          (cons 'frontier coord)
                          (cons 'motif-key 12)))))
          (check (cdr (assq 'stratum-early-exit? (pipeline-outcome-value r3))) => #f))))

    (test-case "VsyncAdmissionStage rejects closed vsync guard"
      (let ((g (vsync-pre-wave-guard-create)))
        (check (engine-contract-admissible? VsyncPreWaveAdmissionGuard.
                 (list (cons 'ui-headroom-us 8333) (cons 'vsync-guard g)))
               => #t)
        (vsync-pre-wave-close! g)
        (check (engine-contract-admissible? VsyncPreWaveAdmissionGuard.
                 (list (cons 'ui-headroom-us 8333) (cons 'vsync-guard g)))
               => #f)
        (let ((r (.call EpistemicServingPipeline. run
                   (list (cons 'ui-headroom-us 8333) (cons 'vsync-guard g)))))
          (check (pipeline-outcome-status r) => 'rejected))))

    (test-case "(residency +frontier-governance) Yuanxu Feature contract and typed interface dispatch"
      (let* ((refined (EnableFrontierGovernance (.o)))
             (exports (.@ refined frontier-governance))
             (coord   (frontier-governance-create 16 64))
             (fg-if   ((.@ exports make-iface) coord))
             (vs-g    (vsync-pre-wave-guard-create))
             (vs-if   ((.@ exports make-vsync-iface) vs-g)))
        (check (.@ fg-feat.Feature refine) => EnableFrontierGovernance)
        (check (.@ fg-feat.Feature contract) => FrontierGovernanceFeatureContract)
        (check (.@ exports feature) => 'epistemic-frontier-governance)
        (check (.@ exports engine) => FrontierGovernanceEngine.)
        (check (.@ exports vsync-guard) => VsyncPreWaveAdmissionGuard.)
        (check (.@ exports stratum-exit-bridge) => MarginCertifiedStratumExitBridge.)
        (using (fg fg-if :- FrontierGovernanceIface)
          (check (fg.closed?) => #f)
          (check (fg.all-engines-safe?) => #t)
          (check (fg.graph-epoch) => 1)
          (check (fg.rewind-epoch) => 1)
          (check (fg.godelian-epoch) => 1)
          (let ((res (fg.certify-depth-exit-slab! 24 20000 1000 15 1200 -1)))
            (check (vector? res) => #t)
            (check (vector-ref res 0) => #t))
          (check (pair? (fg.telemetry)) => #t))
        (using (vs vs-if :- VsyncWaveGuardIface)
          (check (vs.closed?) => #f)
          (check (>= (vs.ui-headroom-us) 5333) => #t)
          (let* ((ep1 (vs.begin-frame! 0 0))
                 (adm (vs.admit! 1200 1200 #t)))
            (check (>= ep1 1) => #t)
            (check (vector? adm) => #t)
            (check (vector-ref adm 0) => #t))
          (check (pair? (vs.telemetry)) => #t))
        (frontier-governance-close! coord)
        (vsync-pre-wave-close! vs-g)
        (using (fg fg-if :- FrontierGovernanceIface)
          (check (fg.closed?) => #t))
        (using (vs vs-if :- VsyncWaveGuardIface)
          (check (vs.closed?) => #t))))

    (test-case "(decode +epistemic-coupling) and (evolution +probationary-distiller) Yuanxu Feature contracts and typed interfaces"
      (let* ((eb-ref (EnableDecodeEpistemicBridge (.o)))
             (eb-exp (.@ eb-ref epistemic-bridge))
             (eb-if  (.@ eb-exp bridge-iface))
             (pd-ref (EnableProbationaryDistiller (.o)))
             (pd-exp (.@ pd-ref probationary-distiller))
             (dist   ((.@ pd-exp create) 64 2 4))
             (pd-if  ((.@ pd-exp make-iface) dist)))
        (check (.@ eb-feat.Feature refine) => EnableDecodeEpistemicBridge)
        (check (.@ eb-feat.Feature contract) => DecodeEpistemicBridgeFeatureContract)
        (check (.@ eb-feat.Feature requires) => '(epistemic-collapse/epistemic-orchestrator))
        (check (.@ eb-exp pipeline) => EpistemicServingPipeline.)
        (check (.@ eb-exp telemetry) => EpistemicServingTelemetryCollector.)
        (using (eb eb-if :- EpistemicDecodeBridgeIface)
          (let* ((s1 (make-structural-bifurcation-slot 0 #b0001 #b0010 1 2 'a))
                 (s2 (make-structural-bifurcation-slot 1 #b0100 #b1000 1 2 'b))
                 (panels (eb.fold-panels (list s1 s2) #t 4)))
            (check (length panels) => 1)
            (check (eb.pairwise-disjoint? (car panels)) => #t))
          (check (eb.activate-bundle!) => #t))
        (check (.@ pd-feat.Feature refine) => EnableProbationaryDistiller)
        (check (.@ pd-feat.Feature contract) => ProbationaryDistillerFeatureContract)
        (check (.@ pd-exp distiller) => ProbationaryDistillerEngine.)
        (using (pd pd-if :- ProbationaryDistillerIface)
          (check (pd.closed?) => #f)
          (check (pd.k-threshold) => 2)
          (let ((r1 (pd.observe! 101 202 #b0001 "ok" 0))
                (r2 (pd.observe! 101 202 #b0001 "ok" 0)))
            (check (vector-ref r1 0) => 'probation)
            (check (vector-ref r2 0) => 'promote))
          (check (pd.purge-cone! #b0001) => 0)
          (check (>= (pd.purge-epoch) 2) => #t)
          (check (pair? (pd.telemetry)) => #t))
        (probationary-distiller-close! dist)
        (using (pd pd-if :- ProbationaryDistillerIface)
          (check (pd.closed?) => #t))))))
