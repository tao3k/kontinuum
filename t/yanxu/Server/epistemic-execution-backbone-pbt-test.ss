;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/t/yanxu/Server/epistemic-execution-backbone-pbt-test
;;; Feature:   Declarative `Std.Testing` PBT, O(1) complexity law, benchmark,
;;;            and Actor-Fanout `-:p4` lock-free seqlock verification suite for
;;;            `runtime/emmu-kv/epistemic-arena.ss` and
;;;            `server/actor-protocol/features/epistemic-control/epistemic-execution-backbone.ss`.

(import :std/test
        :std/sync/atomic
        :std/sync/threads
        (only-in :clan/poo/object .o .@)
        :tao3k/kontinuum/std/testing/types
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/pipelines/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/runtime/emmu-kv/epistemic-arena
        :tao3k/kontinuum/runtime/emmu-kv/delc-graph-session
        :tao3k/kontinuum/runtime/residency/features/epistemic-backbone/types
        :tao3k/kontinuum/runtime/residency/features/epistemic-backbone/objects
        (prefix-in :tao3k/kontinuum/runtime/residency/features/epistemic-backbone/interface bb-feat.)
        :tao3k/kontinuum/runtime/residency/features/frontier-governance/core
        :tao3k/kontinuum/runtime/residency/features/frontier-governance/coordinator
        :tao3k/kontinuum/runtime/residency/features/epistemic-backbone/pipeline
        (only-in :tao3k/kontinuum/server/http-plane/metrics-routes
                 build-std-telemetry-prometheus-metrics))

(export epistemic-execution-backbone-spec-test
        epistemic-execution-backbone-pbt-test)

(def (%make-fused-vecs)
  (let ((sc (make-s64vector 2 0))
        (bi (make-s64vector 2 0)))
    (s64vector-set! sc 0 2)
    (s64vector-set! bi 0 3)
    (s64vector-set! sc 1 5)
    (s64vector-set! bi 1 7)
    ;; 5*(2*x + 3) + 7 = 10*x + 22
    (values sc bi 10 22)))

(def (%make-filled-u8 (n : :fixnum) (byte-val : :fixnum))
  (make-u8vector n (fxand byte-val #xFF)))

(def (%u8-uniform? (bv : :u8vector) (n : :fixnum)) => :boolean
  (if (fx<= n 0)
    #t
    (let ((b0 (u8vector-ref bv 0)))
      (let lp ((i 1))
        (cond
          ((fx>= i n) #t)
          ((fx= (u8vector-ref bv i) b0) (lp (fx+ i 1)))
          (else #f))))))

(define-algorithm-spec EpistemicExecutionBackboneSpec. [AlgorithmVerificationSpec.]
  (engine: EpistemicExecutionBackboneEngine.)
  (feature: 'epistemic-execution-backbone)

  (properties
    (property "quadruple-epoch-supersession-and-godelian-fence-blocks-stale-silicon-and-residual" (spec)
      (trials: 32)
      (seed: 20261209)
      ((k-ops (gen-fixnum-range 8 256))
       (val-in (gen-fixnum-range 1 200)))
      (let ((bb (epistemic-backbone-create 48 32 16 28000 #f)))
        (let-values (((sc bi fs fb) (%make-fused-vecs)))
          (let-values (((cert-ok? _cv slot gep rep ggep dep)
                        (epistemic-backbone-certify-silicon-tile!
                          bb sc bi 2 fs fb 64 0 8 16 8 400 12 #f #t #f)))
            (let ((buf (make-s64vector 64 val-in))
                  (raw (make-s64vector 64 105))
                  (res (make-s64vector 64 5)))
              ;; Set matching symbolic predictors on all 64 srt-engine lanes
              (let lp ((i 0))
                (when (fx< i 64)
                  (frontier-set-residual-predictor! (epistemic-execution-backbone-frontier bb) i 100)
                  (lp (fx+ i 1))))
              (let-values (((ex1? _ev1 _isl1 wrote1)
                            (epistemic-backbone-route-and-execute-silicon-tile!
                              bb slot k-ops 0 1 128 buf gep rep ggep dep))
                           ((f1? _fv1 _a1)
                            (epistemic-backbone-fold-and-transport-residual!
                              bb 64 #t #t 77 500 50 2 raw res gep rep dep)))
                ;; Lattice supersession advances dredEpoch & rewindEpoch and closes silicon fence!
                (let ((dep2 (epistemic-backbone-on-supersession! bb)))
                  (let-values (((ex-stale? stale-v _isl2 _w2)
                                (epistemic-backbone-route-and-execute-silicon-tile!
                                  bb slot k-ops 0 1 128 buf gep rep ggep dep))
                               ((f-stale? f-stale-v _a2)
                                (epistemic-backbone-fold-and-transport-residual!
                                  bb 64 #f #f 0 500 50 2 raw res gep rep dep))
                               ((cert2? _cv2 slot2 gep2 rep2 ggep2 dep2b)
                                (epistemic-backbone-certify-silicon-tile!
                                  bb sc bi 2 fs fb 64 0 8 16 8 400 12 #f #t #f)))
                    ;; Sovereign Godelian epoch advance also closes silicon fence!
                    (let ((ggep3 (epistemic-backbone-advance-godelian-epoch! bb #t)))
                      (let-values (((ex-god? god-v _isl3 _w3)
                                    (epistemic-backbone-route-and-execute-silicon-tile!
                                      bb slot2 k-ops 0 1 128 buf gep2 rep2 ggep2 dep2b)))
                        (and cert-ok? ex1? (fx= wrote1 8)
                             (fx= (s64vector-ref buf 16) (fx+ (fx* 10 val-in) 22))
                             f1?
                             (fx= dep2 (fx+ dep 1))
                             (not ex-stale?) (eq? stale-v 'reject-stale-quadruple-epoch)
                             (not f-stale?) (eq? f-stale-v 'reject-stale-causal-epoch)
                             cert2?
                             (fx= ggep3 (fx+ ggep2 1))
                             (not ex-god?) (eq? god-v 'reject-stale-quadruple-epoch)
                             (epistemic-backbone-all-ten-engines-safe? bb))))))))))))

    (property "mcde-depth-exit-vs-recurrent-barrier-and-zero-swap-stream" (spec)
      (trials: 32)
      (seed: 20261210)
      ((exit-layer (gen-fixnum-range 16 30))
       (z2 (gen-fixnum-range 10 500)))
      (let* ((bb  (epistemic-backbone-create 32 32 16 28000 #f))
             (z1-wide (fx+ z2 8000))
             (z1-tight (fx+ z2 10)))
        (let-values (((ok-exit? v-exit saved-l saved-b)
                      (epistemic-backbone-certify-depth-and-stream!
                        bb exit-layer z1-wide z2 12 800 65536 100 220))
                     ((ok-stream? v-stream _sl _sp)
                      (epistemic-backbone-certify-depth-and-stream!
                        bb exit-layer z1-tight z2 12 800 65536 100 220))
                     ((ok-sev? v-sev sev-sl sev-sb)
                      (epistemic-backbone-certify-depth-and-stream!
                        bb exit-layer z1-wide z2 12 800 65536 100 220 0)))
          (and ok-exit?
               (eq? v-exit 'mcde-halted-zero-swap-stream)
               (fx= saved-l (fx- 32 exit-layer))
               (fx> saved-b 0)
               ok-stream?
               (eq? v-stream 'streamed-next-layer-fenced)
               ok-sev?
               (eq? v-sev 'sev-certified-depth-exit)
               (fx= sev-sl (fx- 32 exit-layer))
               (fx> sev-sb 0)
               (epistemic-backbone-all-ten-engines-safe? bb)))))

    (property "plane-a-seqlock-and-eviction-enforces-tenant-isolation" (spec)
      (trials: 32)
      (seed: 20261211)
      ((slot (gen-fixnum-range 0 15))
       (dom-a (gen-fixnum-range 100 5000))
       (byte-tag (gen-fixnum-range 1 250)))
      (let* ((arena (emmu-arena-create-direct 16))
             (dom-b (fx+ dom-a 1))
             (hsp   (%make-filled-u8 32 byte-tag))
             (gsig  (%make-filled-u8 16 byte-tag))
             (out-sp (make-u8vector 32 0))
             (out-meta (make-u32vector 4 0))
             (out5     (make-u32vector 5 0))
             (gen    (emmu-publish-direct! arena slot hsp gsig dom-a 32 1024 0 100 1))
             (rd-ok  (emmu-pcore-read-direct arena slot dom-a 8 out-sp out-meta))
             (rd-x   (emmu-pcore-read-direct arena slot dom-b 8 out-sp out-meta))
             (gs-ok  (emmu-ghost-scan-direct arena gsig dom-a 0 out5))
             (ghit1  (u32vector-ref out5 0))
             (ev-ok  (emmu-evict-slot-direct! arena slot))
             (rd-ev  (emmu-pcore-read-direct arena slot dom-a 8 out-sp out-meta))
             (gs-ev  (emmu-ghost-scan-direct arena gsig dom-a 0 out5))
             (ghit2  (u32vector-ref out5 0)))
        (emmu-arena-free-direct! arena)
        (and (fx> gen 0)
             (fx= rd-ok 1)
             (fx= (u8vector-ref out-sp 0) byte-tag)
             (fx= (u8vector-ref out-sp 31) byte-tag)
             (fx= (u32vector-ref out-meta 1) dom-a)
             (fx= rd-x 0)
             (fx= gs-ok 1)
             (fx= ghit1 1)
             (fx= ev-ok 1)
             (fx= rd-ev 0)
             (fx= gs-ev 1)
             (fx= ghit2 0)
             (emmu-arena-closed-direct? arena)))))

  (complexity
    (complexity-law "wait-free-plane-a-seqlock-and-ten-engine-audit-O1" (spec)
      (class: 'O-const)
      (sizes: (32 64 128 256))
      (setup: (n)
        (let* ((arena (emmu-arena-create-direct n))
               (bb    (epistemic-backbone-create 48 32 16 28000 #f))
               (slot  (fxquotient n 2)))
          (emmu-publish-direct! arena slot (%make-filled-u8 32 77) (%make-filled-u8 16 77)
                                7001 64 1024 0 100 1)
          (list arena bb slot (make-u8vector 32 0) (make-u32vector 4 0))))
      (op: (fx _n)
        (let ((arena (list-ref fx 0))
              (bb    (list-ref fx 1))
              (slot  (list-ref fx 2))
              (osp   (list-ref fx 3))
              (om4   (list-ref fx 4)))
          (let lp ((i 0) (acc 0))
            (if (fx>= i 200)
              acc
              (let ((ok (emmu-pcore-read-direct arena slot 7001 4 osp om4)))
                (lp (fx+ i 1)
                    (fx+ acc ok (if (epistemic-backbone-all-ten-engines-safe? bb) 1 0))))))))
      (samples: 5)
      (max-slope: 0.40)))

  (benchmarks
    (benchmark "epistemic-backbone-ten-engine-hot-path" (spec)
      (iters: 500)
      (warmup: 50)
      (samples: 5)
      (setup: ()
        (let ((arena (emmu-arena-create-direct 64))
              (bb    (epistemic-backbone-create 48 32 16 28000 #f)))
          (emmu-publish-direct! arena 3 (%make-filled-u8 32 42) (%make-filled-u8 16 42)
                                7001 64 1024 0 100 1)
          (list arena bb (make-u8vector 32 0) (make-u32vector 4 0))))
      (op: (fx)
        (let ((arena (list-ref fx 0))
              (bb    (list-ref fx 1))
              (osp   (list-ref fx 2))
              (ometa (list-ref fx 3)))
          (let ((ok (emmu-pcore-read-direct arena 3 7001 4 osp ometa)))
            (if (and (fx= ok 1) (epistemic-backbone-all-ten-engines-safe? bb)) 1 0)))))))

(define-algorithm-test-suite epistemic-execution-backbone-spec-test
  "Server.epistemic-plane Ten-Engine Execution Backbone PBT, O(1) & Bench"
  EpistemicExecutionBackboneSpec.)

(def epistemic-execution-backbone-pbt-test
  (test-suite "Epistemic Execution Backbone: Lock-Free Plane-A fan-out, DELC Pipeline, CLOS-MOP & Atomic Shutdown"
    (test-case "Actor-Fanout lock-free Plane-A seqlock stress: 0 torn reads under concurrent publish/evict"
      (let* ((arena (emmu-arena-create-direct 16))
             (hsp-a (%make-filled-u8 32 #x5A))
             (hsp-b (%make-filled-u8 32 #xA5))
             (gsg-a (%make-filled-u8 16 #x5A))
             (gsg-b (%make-filled-u8 16 #xA5))
             (stop? (make-atomic-fxbox 0))
             (torn  (make-atomic-fxbox 0))
             (reads (make-atomic-fxbox 0)))
        (emmu-publish-direct! arena 0 hsp-a gsg-a 7001 64 1024 0 100 1)
        (let ((writer
               (spawn
                 (lambda ()
                   (let lp ((i 0))
                     (when (fx< i 400)
                       (let ((even? (fx= (fxand i 1) 0)))
                         (if (fx= (fxmodulo i 7) 0)
                           (emmu-evict-slot-direct! arena 0)
                           (emmu-publish-direct! arena 0
                                                 (if even? hsp-a hsp-b)
                                                 (if even? gsg-a gsg-b)
                                                 7001 64 1024 0 100 1)))
                       (lp (fx+ i 1))))
                   (atomic-fxbox-set! stop? 1 (memory-order release)))))
              (mk-reader
               (lambda ()
                 (spawn
                   (lambda ()
                     (let ((osp (make-u8vector 32 0))
                           (om4 (make-u32vector 4 0)))
                       (let lp ()
                         (when (fx= (atomic-fxbox-ref stop? (memory-order acquire)) 0)
                           (when (fx= (emmu-pcore-read-direct arena 0 7001 8 osp om4) 1)
                             (atomic-fxbox-fetch-add! reads 1 (memory-order relaxed))
                             (unless (and (%u8-uniform? osp 32)
                                          (or (fx= (u8vector-ref osp 0) #x5A)
                                              (fx= (u8vector-ref osp 0) #xA5)))
                               (atomic-fxbox-fetch-add! torn 1 (memory-order relaxed))))
                           (lp)))))))))
          (let ((r1 (mk-reader)) (r2 (mk-reader)))
            (thread-join! writer)
            (thread-join! r1)
            (thread-join! r2)
            (check (fx= (atomic-fxbox-ref torn (memory-order acquire)) 0) => #t)
            (check (fx>= (atomic-fxbox-ref reads (memory-order acquire)) 1) => #t)
            (emmu-arena-free-direct! arena)
            (check (emmu-arena-closed-direct? arena) => #t)))))

    (test-case "Live DELC-GraphKV pipeline 0-GPU closure, supersession coupling, CLOS-MOP & atomic shutdown"
      (let* ((rt-key (list 'mock-rt))
             (bb     (epistemic-backbone-for-runtime rt-key))
             (msgs1  (list (hash ("role" "system") ("content" "Track project constraints."))
                           (hash ("role" "user") ("content" "Owner is Alice. Budget limit is $50,000."))))
             (msgs2  (append msgs1
                             (list (hash ("role" "assistant") ("content" "Noted."))
                                   (hash ("role" "user") ("content" "Final audit: summarize current active constraints?")))))
             (msgs3  (append msgs2
                             (list (hash ("role" "assistant") ("content" "Summary."))
                                   (hash ("role" "user") ("content" "Update: Budget limit is now $80,000.")))))
             (proj1  (delc-session-execute-turn! rt-key msgs1))
             (proj2  (delc-session-execute-turn! rt-key msgs2))
             (proj3  (delc-session-execute-turn! rt-key msgs3)))
        ;; CLOS-MOP registration & scientific regime specializations
        (check (fx= (.@ EpistemicExecutionBackboneEngine. backed-engines) 12) => #t)
        (check (engine-contract-admissible? EpistemicExecutionBackboneEngine. (list (cons 'backbone bb))) => #t)
        (check (not (not (member 'twelve-engine-still-slab-closure
                                 (engine-capabilities EpistemicExecutionBackboneEngine.)))) => #t)
        (check (cdr (assq 'mode (engine-specialize EpistemicExecutionBackboneEngine. ColdNoveltyServingRegime.)))
               => 'cold-novelty-depth-exit-and-lowmem-stream)
        (check (cdr (assq 'mode (engine-specialize EpistemicExecutionBackboneEngine. RecurrentBarrierServingRegime.)))
               => 'recurrent-barrier-guarded-depth-and-folding)
        ;; Cold turn runs through DepthEnergySiliconGovernanceStage
        (let* ((o1 (run-epistemic-backbone-pipeline!
                     (list (cons 'backbone bb)
                           (cons 'lattice-projection proj1)
                           (cons 'depth-query (list 20 8500 500 12 800 65536 100 220)))))
               (r1 (pipeline-outcome-value o1)))
          (check (pipeline-outcome-status o1) => 'completed)
          (check (pair? (assq 'depth-stream-result r1)) => #t)
          (check (cadr (cdr (assq 'depth-stream-result r1))) => 'mcde-halted-zero-swap-stream))
        ;; Read-audit turn short-circuits via SRFI-226 at 0 GPU FLOPs!
        (let* ((o2 (run-epistemic-backbone-pipeline!
                     (list (cons 'backbone bb)
                           (cons 'lattice-projection proj2))))
               (r2 (pipeline-outcome-value o2)))
          (check (pipeline-outcome-status o2) => 'short-circuited)
          (check (cdr (assq 'mode r2)) => 'zero-gpu-symbolic-closure)
          (check (cdr (assq 'gpu-invoked? r2)) => #f))
        ;; Supersession turn bumps dredEpoch & rewindEpoch
        (let ((d0 (epistemic-backbone-dred-epoch bb)))
          (epistemic-backbone-observe-lattice-turn! bb proj3)
          (when (fx> (delc-turn-projection-dred-invalidated-now proj3) 0)
            (check (fx> (epistemic-backbone-dred-epoch bb) d0) => #t)))
        ;; Telemetry hash exposes all 10 engines live
        (let ((th (epistemic-backbone-telemetry-hash bb)))
          (check (hash-ref th "backed_engines") => 12)
          (check (hash-ref th "all_ten_engines_safe") => #t)
          (check (fx>= (hash-ref th "zero_gpu_closures") 1) => #t)
          (check (fx>= (hash-ref th "depth_exits_admitted") 1) => #t)
          (check (fx> (hash-ref th "dram_bytes_saved") 0) => #t))
        ;; Exact-once atomic shutdown freezes all 10 engines
        (check (epistemic-backbone-close! bb) => #t)
        (check (epistemic-backbone-close! bb) => #f)
        (check (epistemic-backbone-closed? bb) => #t)
        (check (epistemic-backbone-all-ten-engines-safe? bb) => #f)
        (check (engine-contract-admissible? EpistemicExecutionBackboneEngine. (list (cons 'backbone bb))) => #f)
        (check (epistemic-backbone-observe-lattice-turn! bb proj2) => 'reject-closed)
        (delc-session-reset! rt-key)
        (epistemic-backbone-reset! rt-key)))

    (test-case "(residency +epistemic-backbone) Yuanxu Feature contract, EpistemicBackboneIface dispatch and live Prometheus telemetry"
      (let* ((refined (EnableEpistemicBackbone (.o)))
             (exports (.@ refined epistemic-backbone))
             (bb      (epistemic-backbone-create))
             (iface   ((.@ exports make-iface) bb))
             (prom    (build-std-telemetry-prometheus-metrics)))
        (check (.@ bb-feat.Feature refine) => EnableEpistemicBackbone)
        (check (.@ bb-feat.Feature contract) => EpistemicBackboneFeatureContract)
        (check (.@ bb-feat.Feature requires) => '(residency/frontier-governance))
        (check (.@ exports feature) => 'epistemic-execution-backbone)
        (check (.@ exports engine) => EpistemicExecutionBackboneEngine.)
        (check (.@ exports pipeline) => EpistemicBackbonePipeline.)
        (check (.@ exports telemetry) => EpistemicBackboneTelemetryCollector.)
        (using (b iface :- EpistemicBackboneIface)
          (check (b.closed?) => #f)
          (check (b.all-engines-safe?) => #t)
          (check (b.dred-epoch) => 1)
          (check (b.repair-epoch) => 1)
          (check (>= (b.fabric-rewind-epoch) 0) => #t)
          (let ((res (b.certify-depth-and-stream! 20 8500 500 12 800 65536 100 220 -1)))
            (check (vector? res) => #t)
            (check (vector-ref res 0) => #t))
          (let ((th (b.telemetry-hash)))
            (check (hash-ref th "backed_engines") => 12)
            (check (hash-ref th "all_engines_safe") => #t)))
        (check (and (pair? (filter (lambda (ln)
                                     (and (string? ln)
                                          (>= (string-length ln) 22)
                                          (let lp ((i 0))
                                            (cond
                                              ((fx> (fx+ i 22) (string-length ln)) #f)
                                              ((string=? (substring ln i (fx+ i 22))
                                                         "backbone_pipeline_runs") #t)
                                              (else (lp (fx+ i 1)))))))
                                   prom))
                    #t)
               => #t)
        (epistemic-backbone-close! bb)
        (using (b iface :- EpistemicBackboneIface)
          (check (b.closed?) => #t))))))
