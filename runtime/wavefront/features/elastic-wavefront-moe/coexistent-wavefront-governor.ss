;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/coexistent-wavefront-governor
;;; Feature:   `(wavefront +elastic-wavefront-moe)` — Live GPU OS-Coexistent Elastic
;;;            MoE Governor (`<= 9.5 GiB` UMA, `bit 61` `MTLPurgeableStateEmpty` purge,
;;;            `bit 63` `MADV_WILLNEED` Intent/Reasoning pre-advise, `<= 8 ms` VSync
;;;            Micro-Quantum Pacing, and Live `mg_moe_q2_eora_gemv_b` GPU Executor).

(import (only-in :std/iter in-range)
        (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-yield!)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-memory-telemetry? host-os-detailed-memory-telemetry
                 host-memory-telemetry-total-ram-mib host-memory-telemetry-effective-avail-mib
                 host-memory-telemetry-swapout-pages-per-s host-memory-telemetry-kernel-pressure-level)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops pack-gpu-dispatch-256b!)
        (only-in :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
                 pre-wired-pool-state pre-wired-pool-state? pre-wired-pool-state-layers-vec
                 pre-wired-pool-state-e2s-vec pre-wired-pool-slot pre-wired-pool-slot-expert-id
                 pre-wired-pool-slot-expert-id-set! pre-wired-pool-slot-hot? pre-wired-pool-slot-hot?-set!
                 pre-wired-pool-slot-last-gpu-epoch pre-wired-pool-slot-pinned-wave-epoch
                 pre-wired-pool-slot-freq pre-wired-pool-slot-freq-set!
                 pre-wired-pool-state-completed-epoch)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/q2-eora-elastic-moe-tiles
                 emit-q2-eora-elastic-moe-tiles-ast)
        (only-in :tao3k/kontinuum/compiler/abi/c-ast render-msl-ast)
        (only-in :tao3k/kontinuum/kernel/s-tile-lang/interface MetalTileLowering.)
        "../../device-program.ss"
        "../../graph-dispatch-encoder.ss"
        "../../holographic-moe-corouter.ss"
        "../../pre-wired-expert-slab-driver-core.ss"
        "./coexistent-spacetime-policy.ss")

(export (struct-out coexistent-wavefront-governor) (struct-out q2-eora-gpu-slab)
  create-coexistent-wavefront-governor coexistent-wavefront-sync-telemetry!
  coexistent-wavefront-bind-intent! coexistent-wavefront-enter-reasoning!
  coexistent-wavefront-retract-clause! coexistent-wavefront-active-sc3-ucap
  coexistent-wavefront-submit-vsync-paced! coexistent-wavefront-governor-stats
  q2-eora-gpu-slab-create! q2-eora-gpu-slab-exec! q2-eora-gpu-slab-close!)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct coexistent-wavefront-governor
  (slab-drv corouter-opt
   (model-q4-mib : :fixnum) (base-core-cap : :fixnum) (vsync-quantum-ms : :fixnum)
   (active-intent-id : :fixnum) (active-clause-id : :fixnum)
   (intent-hints-vec : :t) (clause-owners-ht : :t)
   (last-regime : :symbol) (last-target-mib : :fixnum)
   (last-chunk-layers : :fixnum) (last-ucap : :fixnum)
   (bit61-purges : :fixnum) (bit63-advises : :fixnum) (vsync-yields : :fixnum)
   (max-cb-ms : :flonum) (sync-calls : :fixnum))
  transparent: #t final: #t
  id: tao3k/kontinuum/runtime/wavefront#coexistent-wavefront-governor)

(defstruct q2-eora-gpu-slab
  (prog (rows : :fixnum) (cols : :fixnum) (rank : :fixnum) (pso-id : :fixnum)
   (b-q2 : :fixnum) (b-u : :fixnum) (b-v : :fixnum) (b-x : :fixnum) (b-y : :fixnum)
   (max-batch : :fixnum) (tape-u8 : :u8vector) (q2-bytes : :integer) (closed? : :boolean))
  transparent: #t final: #t
  id: tao3k/kontinuum/runtime/wavefront#q2-eora-gpu-slab)

(def (create-coexistent-wavefront-governor
       slab-drv
       model-q4-mib:     (model-q4-mib : :fixnum := 0)
       base-core-cap:    (base-core-cap : :fixnum := 4)
       vsync-quantum-ms: (vsync-quantum-ms : :fixnum := +coexistent-vsync-quantum-ms+)
       corouter:         (corouter-opt #f)) => coexistent-wavefront-governor
  (let* ((nl (if (and (pre-wired-expert-slab-driver? slab-drv)
                      (vector? (pre-wired-expert-slab-driver-layers slab-drv)))
               (vector-length (pre-wired-expert-slab-driver-layers slab-drv)) 0))
         (q4m (if (fx> model-q4-mib 0) model-q4-mib
                (if (pre-wired-expert-slab-driver? slab-drv)
                  (fxmax 1024 (:- (quotient (+ (pre-wired-expert-slab-driver-dense-bytes slab-drv) 1048575) 1048576) :fixnum))
                  1024))))
    (make-coexistent-wavefront-governor
      slab-drv corouter-opt q4m (fxmax 1 base-core-cap) (fxmax 1 vsync-quantum-ms)
      0 0 (make-vector (fxmax 1 nl) '()) (make-hash-table)
      'nominal +coexistent-macbook-active-cap-mib+ (fxmax 1 nl) 0 0 0 0 0.0 0)))

(def (%hints-for-layer hints (li : :fixnum)) => :list
  (cond ((vector? hints) (if (and (fx>= li 0) (fx< li (vector-length hints)) (list? (vector-ref hints li))) (vector-ref hints li) '()))
        ((list? hints) hints)
        (else '())))

;; Purge one cold non-Base-Core slot via real epoch-quiesced `bit 61`
;; (`MTLPurgeableStateEmpty`) unbind in `kont_gpu_dev_bind_file_range`.
(def (%purge-slab-slot-bit61! (drv : pre-wired-expert-slab-driver)
                              (lay : pre-wired-slab-layer)
                              (pool : pre-wired-pool-state)
                              (li : :fixnum) (slot-idx : :fixnum) (eid : :fixnum)) => :boolean
  (let* ((prog (pre-wired-expert-slab-driver-prog drv))
         (gwv  (pre-wired-slab-layer-slot-gu-wids lay))
         (uwv  (pre-wired-slab-layer-slot-up-wids lay))
         (dwv  (pre-wired-slab-layer-slot-dn-wids lay))
         (e2s  (:- (vector-ref (pre-wired-pool-state-e2s-vec pool) li) :s32vector))
         (svec (:- (vector-ref (pre-wired-pool-state-layers-vec pool) li) :vector))
         (sl   (:- (vector-ref svec slot-idx) pre-wired-pool-slot))
         (ce   (pre-wired-pool-state-completed-epoch pool)))
    (if (or (fx> (pre-wired-pool-slot-last-gpu-epoch sl) ce)
            (fx> (pre-wired-pool-slot-pinned-wave-epoch sl) ce)
            (fx< slot-idx 0) (fx>= slot-idx (s32vector-length gwv)))
      #f
      (let ((purged? #f))
        (when (fx>= (s32vector-ref gwv slot-idx) 0)
          (gpu-prog-unbind-weight-slice! prog (s32vector-ref gwv slot-idx))
          (s32vector-set! gwv slot-idx -1)
          (set! purged? #t))
        (when (and (fx< slot-idx (s32vector-length uwv)) (fx>= (s32vector-ref uwv slot-idx) 0))
          (gpu-prog-unbind-weight-slice! prog (s32vector-ref uwv slot-idx))
          (s32vector-set! uwv slot-idx -1)
          (set! purged? #t))
        (when (and (fx< slot-idx (s32vector-length dwv)) (fx>= (s32vector-ref dwv slot-idx) 0))
          (gpu-prog-unbind-weight-slice! prog (s32vector-ref dwv slot-idx))
          (s32vector-set! dwv slot-idx -1)
          (set! purged? #t))
        (when purged?
          (when (and (fx>= eid 0) (fx< eid (s32vector-length e2s)))
            (s32vector-set! e2s eid -1))
          (set! (pre-wired-pool-slot-expert-id sl) -1)
          (set! (pre-wired-pool-slot-hot? sl) #f)
          (set! (pre-wired-pool-slot-freq sl) 0)
          (set! (pre-wired-expert-slab-driver-slice-unbinds drv)
                (fx+ (pre-wired-expert-slab-driver-slice-unbinds drv) 1)))
        purged?))))

;; Contract live GPU expert slices under macOS memory pressure via real `bit 61` purge.
(def (%contract-live-slab-bit61! (gov : coexistent-wavefront-governor)
                                 (max-per-layer : :fixnum)) => :fixnum
  (using (g gov :- coexistent-wavefront-governor)
    (let ((drv g.slab-drv))
      (if (or (not (pre-wired-expert-slab-driver? drv))
              (pre-wired-expert-slab-driver-closed? drv)
              (fx<= max-per-layer 0))
        0
        (let ((lays (pre-wired-expert-slab-driver-layers drv))
              (pool (pre-wired-expert-slab-driver-pool drv))
              (freed 0))
          (when (and (vector? lays) (pre-wired-pool-state? pool))
            (let ((nl (vector-length lays)))
              (do ((li 0 (fx+ li 1))) ((fx>= li nl))
                (let* ((lay  (:- (vector-ref lays li) pre-wired-slab-layer))
                       (svec (:- (vector-ref (pre-wired-pool-state-layers-vec pool) li) :vector))
                       (ns   (vector-length svec))
                       (hints (%hints-for-layer g.intent-hints-vec li))
                       (did  0))
                  (do ((si g.base-core-cap (fx+ si 1))) ((or (fx>= si ns) (fx>= did max-per-layer)))
                    (let* ((sl  (:- (vector-ref svec si) pre-wired-pool-slot))
                           (eid (pre-wired-pool-slot-expert-id sl)))
                      (when (and (fx>= eid g.base-core-cap)
                                 (not (memv eid hints))
                                 (%purge-slab-slot-bit61! drv lay pool li si eid))
                        (set! did (fx+ did 1))
                        (set! freed (fx+ freed 1)))))))))
          (set! g.bit61-purges (fx+ g.bit61-purges freed))
          freed)))))

;; Mid-run OS-Coexistent telemetry sync: classifies macOS UMA regime, enforces
;; `<= 9.5 GiB` desktop ceiling, computes VSync superblock chunks, and triggers
;; real `bit 61` (`MTLPurgeableStateEmpty`) purge when pressure rises.
(def (coexistent-wavefront-sync-telemetry!
       (gov : coexistent-wavefront-governor)
       telemetry:    (tel-opt #f)
       full-wave-ms: (full-wave-ms : :fixnum := 24))
  (using (g gov :- coexistent-wavefront-governor)
    (let* ((tel   (if (host-memory-telemetry? tel-opt) tel-opt (host-os-detailed-memory-telemetry)))
           (tram  (host-memory-telemetry-total-ram-mib tel))
           (avail (host-memory-telemetry-effective-avail-mib tel))
           (swps  (host-memory-telemetry-swapout-pages-per-s tel))
           (plvl  (host-memory-telemetry-kernel-pressure-level tel))
           (fg    (coexistent-foreground-reserve-mib tram))
           (tgt   (coexistent-target-working-set-mib tram avail g.model-q4-mib swps plvl))
           (nl    (if (and (pre-wired-expert-slab-driver? g.slab-drv)
                           (vector? (pre-wired-expert-slab-driver-layers g.slab-drv)))
                    (vector-length (pre-wired-expert-slab-driver-layers g.slab-drv))
                    40))
           (chk   (vsync-micro-quantum-chunk-layers nl full-wave-ms g.vsync-quantum-ms))
           (reg   (cond
                    ((or (fx> swps 0) (fx>= plvl 2)) 'critical-survival)
                    ((or (fx= plvl 1) (fx< avail fg)) 'coexist-trim)
                    (else 'nominal)))
           (purged (cond
                     ((eq? reg 'critical-survival) (%contract-live-slab-bit61! gov 4))
                     ((eq? reg 'coexist-trim)      (%contract-live-slab-bit61! gov 2))
                     (else 0))))
      (set! g.sync-calls (fx+ g.sync-calls 1))
      (set! g.last-regime reg)
      (set! g.last-target-mib tgt)
      (set! g.last-chunk-layers chk)
      (values reg tgt chk purged))))

;; Proactive Intent hot-reload: `bit 63` (`MADV_WILLNEED`) pre-advise + Plane-0 hologram.
(def (coexistent-wavefront-bind-intent! (gov : coexistent-wavefront-governor) (intent-id : :fixnum) expert-hints) => :fixnum
  (using (g gov :- coexistent-wavefront-governor)
    (set! g.active-intent-id intent-id)
    (let ((drv g.slab-drv) (advised 0) (coords '()))
      (when (and (pre-wired-expert-slab-driver? drv) (not (pre-wired-expert-slab-driver-closed? drv))
                 (vector? (pre-wired-expert-slab-driver-layers drv)))
        (let* ((prog (pre-wired-expert-slab-driver-prog drv))
               (lays (pre-wired-expert-slab-driver-layers drv))
               (nl   (vector-length lays)))
          (when (fx< (vector-length g.intent-hints-vec) nl) (set! g.intent-hints-vec (make-vector nl '())))
          (do ((li 0 (fx+ li 1))) ((fx>= li nl))
            (let ((hs (%hints-for-layer expert-hints li)) (lay (:- (vector-ref lays li) pre-wired-slab-layer)))
              (vector-set! g.intent-hints-vec li hs)
              (for-each
                (lambda (eid)
                  (when (and (fixnum? eid) (fx>= eid 0) (fx< eid (pre-wired-slab-layer-n-experts lay)))
                    (gpu-prog-advise-file-range! prog (pre-wired-slab-layer-gu-path lay)
                      (+ (pre-wired-slab-layer-gu-base-off lay) (* eid (pre-wired-slab-layer-gu-stride lay)))
                      (pre-wired-slab-layer-gu-stride lay))
                    (gpu-prog-advise-file-range! prog (pre-wired-slab-layer-dn-path lay)
                      (+ (pre-wired-slab-layer-dn-base-off lay) (* eid (pre-wired-slab-layer-dn-stride lay)))
                      (pre-wired-slab-layer-dn-stride lay))
                    (set! coords (cons (cons li eid) coords)) (set! advised (fx+ advised 1))))
                hs)))))
      (when (and (holographic-moe-corouter? g.corouter-opt) (pair? coords))
        (holographic-moe-corouter-upload-coords! g.corouter-opt (reverse coords)))
      (set! g.bit63-advises (fx+ g.bit63-advises advised))
      advised)))

;; Bind predicted experts for an active Reasoning clause (`clause-id`).
(def (coexistent-wavefront-enter-reasoning!
       (gov : coexistent-wavefront-governor) (clause-id : :fixnum) predicted-experts) => :fixnum
  (using (g gov :- coexistent-wavefront-governor)
    (set! g.active-clause-id clause-id)
    (hash-put! g.clause-owners-ht clause-id predicted-experts)
    (coexistent-wavefront-bind-intent! gov g.active-intent-id predicted-experts)))

;; Causal Zero-Zombie Clause Unload: immediately `bit 61` (`MTLPurgeableStateEmpty`)
;; purges experts owned exclusively by a retracted/folded reasoning clause.
(def (coexistent-wavefront-retract-clause!
       (gov : coexistent-wavefront-governor) (dead-clause-id : :fixnum)) => :fixnum
  (using (g gov :- coexistent-wavefront-governor)
    (let ((owned (hash-get g.clause-owners-ht dead-clause-id))
          (drv   g.slab-drv)
          (freed 0))
      (hash-remove! g.clause-owners-ht dead-clause-id)
      (when (fx= g.active-clause-id dead-clause-id) (set! g.active-clause-id 0))
      (when (and owned (pre-wired-expert-slab-driver? drv)
                 (not (pre-wired-expert-slab-driver-closed? drv)))
        (let ((lays (pre-wired-expert-slab-driver-layers drv))
              (pool (pre-wired-expert-slab-driver-pool drv)))
          (when (and (vector? lays) (pre-wired-pool-state? pool))
            (do ((li 0 (fx+ li 1))) ((fx>= li (vector-length lays)))
              (let ((eids (%hints-for-layer owned li))
                    (lay  (:- (vector-ref lays li) pre-wired-slab-layer))
                    (e2s  (:- (vector-ref (pre-wired-pool-state-e2s-vec pool) li) :s32vector)))
                (for-each
                  (lambda (eid)
                    (when (and (fixnum? eid) (fx>= eid g.base-core-cap)
                               (fx< eid (s32vector-length e2s)))
                      (let ((si (s32vector-ref e2s eid)))
                        (when (and (fx>= si g.base-core-cap)
                                   (%purge-slab-slot-bit61! drv lay pool li si eid))
                          (set! freed (fx+ freed 1))))))
                  eids))))))
      (set! g.bit61-purges (fx+ g.bit61-purges freed))
      freed)))

;; Compute active `SC-3` `u_cap` directly from live driver stratum & entropy.
(def (coexistent-wavefront-active-sc3-ucap
       (gov : coexistent-wavefront-governor) (B : :fixnum) (K : :fixnum) (E : :fixnum)
       (entropy-mbits : :fixnum := 1000)) => :fixnum
  (using (g gov :- coexistent-wavefront-governor)
    (let* ((over? (or (not (pre-wired-expert-slab-driver? g.slab-drv))
                      (not (pre-wired-expert-slab-driver-clean-mmap-admissible? g.slab-drv))))
           (ucap  (sc3-speculative-union-cap over? B K E entropy-mbits)))
      (set! g.last-ucap ucap)
      ucap)))

;; VSync Micro-Quantum Superblock Submission: splits `[op-start, op-end)` across
;; `<= quantum-ms` GPU command-buffer chunks and yields between chunks for macOS WindowServer.
(def (coexistent-wavefront-submit-vsync-paced!
       (gov : coexistent-wavefront-governor)
       (prog : gpu-program) (tenc : graph-tape-encoder)
       (op-start : :fixnum) (op-end : :fixnum)
       (B : :fixnum) (pos0 : :fixnum) (run-lm? : :fixnum) (akb : :fixnum)
       (n-layers : :fixnum) (est-wave-ms : :fixnum))
  (using (g gov :- coexistent-wavefront-governor)
    (let* ((spans    (vsync-superblock-layer-spans n-layers est-wave-ms g.vsync-quantum-ms))
           (total-op (fxmax 0 (fx- op-end op-start)))
           (lays     (and (pre-wired-expert-slab-driver? g.slab-drv)
                          (vector? (pre-wired-expert-slab-driver-layers g.slab-drv))
                          (fx= (vector-length (pre-wired-expert-slab-driver-layers g.slab-drv)) n-layers)
                          (pre-wired-expert-slab-driver-layers g.slab-drv)))
           (b-op     (lambda (li)
                       (cond ((fx<= li 0) op-start)
                             ((fx>= li n-layers) op-end)
                             (lays (pre-wired-slab-layer-merge-lo
                                     (:- (vector-ref lays (fx- li 1)) pre-wired-slab-layer)))
                             (else (fx+ op-start (fxquotient (fx* li total-op) n-layers))))))
           (tail-op  (and lays (fx> n-layers 0)
                          (let ((mo (fx+ (pre-wired-slab-layer-moe-dn-op
                                           (:- (vector-ref lays (fx- n-layers 1)) pre-wired-slab-layer)) 1)))
                            (and (fx> mo op-start) (fx< mo op-end) mo))))
           (n-spans  (length spans))
           (max-ms   0.0)
           (rc       0))
      (if (or (fx<= total-op 0) (fx<= n-spans 1))
        (let* ((t0 (host-clock-now-s))
               (tk (graph-tape-submit-range! tenc op-start op-end B pos0 run-lm? akb))
               (wr (if (fx>= tk 0) (gpu-prog-wait-ticket! prog tk) -1))
               (ms (fl* 1000.0 (fl- (host-clock-now-s) t0))))
          (when (fx>= tk 0) (gpu-prog-release-tickets! prog))
          (when (fl> ms g.max-cb-ms) (set! g.max-cb-ms ms))
          (values wr ms 1))
        (let lp ((xs spans) (idx 0))
          (cond
            ((or (null? xs) (not (fx= rc 0))) (values rc max-ms idx))
            (else
             (let* ((sp    (car xs))
                    (last? (null? (cdr xs)))
                    (o0    (b-op (car sp)))
                    (o1    (if last? (if (and tail-op (fx> tail-op o0)) tail-op op-end) (b-op (cdr sp))))
                    (sub!  (lambda (a b lm?)
                             (when (fx> b a)
                               (let* ((t0 (host-clock-now-s))
                                      (tk (graph-tape-submit-range! tenc a b B pos0 lm? akb))
                                      (wr (if (fx>= tk 0) (gpu-prog-wait-ticket! prog tk) -1))
                                      (ms (fl* 1000.0 (fl- (host-clock-now-s) t0))))
                                 (when (fx>= tk 0) (gpu-prog-release-tickets! prog))
                                 (set! rc wr) (when (fl> ms max-ms) (set! max-ms ms))
                                 (when (fl> ms g.max-cb-ms) (set! g.max-cb-ms ms)))))))
               (sub! o0 o1 (if (and last? (fx= o1 op-end)) run-lm? 0))
               (when (and last? (fx= rc 0) tail-op (fx> op-end o1))
                 (host-thread-yield!) (set! g.vsync-yields (fx+ g.vsync-yields 1))
                 (sub! o1 op-end run-lm?)
                 (set! idx (fx+ idx 1)))
               (unless last? (host-thread-yield!) (set! g.vsync-yields (fx+ g.vsync-yields 1)))
               (lp (cdr xs) (fx+ idx 1))))))))))

;; ── Live GPU `Q2_0_EMMU + Hessian-EoRA` Slab Executor (`mg_moe_q2_eora_gemv_b`) ─

(def (%resolve-q2-eora-pso! prog) => :fixnum
  (let ((p (:- (gpu-prog-resolve-pso! prog 1 "mg_moe_q2_eora_gemv_b" -1 0 0 0 0) :fixnum)))
    (if (fx>= p 0) p
      (let* ((msl (render-msl-ast `(msl-unit (include "<metal_stdlib>") (using metal) ,@(emit-q2-eora-elastic-moe-tiles-ast MetalTileLowering.))))
             (rc  (:- (gpu-prog-load-library! prog 6 msl 1) :fixnum)))
        (if (fx< rc 0) -1 (:- (gpu-prog-resolve-pso! prog 6 "mg_moe_q2_eora_gemv_b" -1 0 0 0 0) :fixnum))))))

(def (q2-eora-gpu-slab-create!
       prog (q2-u8 : :u8vector) (u-f32 : :f32vector) (v-f32 : :f32vector)
       (rows : :fixnum) (cols : :fixnum) (rank : :fixnum)
       max-batch: (max-batch : :fixnum := 8)) => q2-eora-gpu-slab
  (let* ((pso (:- (%resolve-q2-eora-pso! prog) :fixnum))
         (_ck (when (fx< pso 0) (error "q2-eora-gpu-slab-create!: failed to resolve mg_moe_q2_eora_gemv_b")))
         (rk  (fxmax 0 (fxmin 32 rank)))
         (bq2 (gpu-prog-alloc-buf! prog (fxmax 64 (u8vector-length q2-u8)) 0))
         (bu  (gpu-prog-alloc-buf! prog (fxmax 64 (fx* (fxmax 1 (fx* rows rk)) 4)) 0))
         (bv  (gpu-prog-alloc-buf! prog (fxmax 64 (fx* (fxmax 1 (fx* rk cols)) 4)) 0))
         (bx  (gpu-prog-alloc-buf! prog (fxmax 64 (fx* (fx* max-batch cols) 4)) 0))
         (by  (gpu-prog-alloc-buf! prog (fxmax 64 (fx* (fx* max-batch rows) 4)) 0)))
    (gpu-prog-write-u8! prog bq2 0 q2-u8 (u8vector-length q2-u8))
    (when (and (fx> rk 0) (fx> (f32vector-length u-f32) 0))
      (gpu-prog-write-f32! prog bu 0 u-f32 (fx* rows rk)))
    (when (and (fx> rk 0) (fx> (f32vector-length v-f32) 0))
      (gpu-prog-write-f32! prog bv 0 v-f32 (fx* rk cols)))
    (make-q2-eora-gpu-slab
      prog rows cols rk pso bq2 bu bv bx by max-batch
      (make-u8vector 256 0) (u8vector-length q2-u8) #f)))

(def (q2-eora-gpu-slab-exec!
       (slab : q2-eora-gpu-slab) (x-f32 : :f32vector) (y-out : :f32vector)
       (B : :fixnum := 1) add-y?: (add-y? : :boolean := #f)) => :fixnum
  (using (s slab :- q2-eora-gpu-slab)
    (let* ((eb   (fxmax 1 (fxmin B s.max-batch)))
           (gx   (fxquotient (fx+ s.rows 3) 4))
           (tape s.tape-u8))
      (gpu-prog-write-f32! s.prog s.b-x 0 x-f32 (fx* eb s.cols))
      (when add-y? (gpu-prog-write-f32! s.prog s.b-y 0 y-out (fx* eb s.rows)))
      (pack-gpu-dispatch-256b!
        tape 0 +dev-disp-tg+ s.pso-id gx eb 1 128 1 1
        (list (list 0 (bitwise-ior +dev-buf-device+ s.b-q2))
              (list 1 (bitwise-ior +dev-buf-device+ s.b-x))
              (list 2 (bitwise-ior +dev-buf-device+ s.b-u))
              (list 3 (bitwise-ior +dev-buf-device+ s.b-v))
              (list 4 (bitwise-ior +dev-buf-device+ s.b-y)))
        (list (list 5 s.rows) (list 6 s.cols) (list 7 eb) (list 8 s.rank) (list 9 (if add-y? 1 0))))
      (let* ((tk (:- (gpu-prog-submit-tape! s.prog tape 1) :fixnum))
             (rc (if (fx>= tk 0) (:- (gpu-prog-wait-ticket! s.prog tk) :fixnum) -1)))
        (when (fx>= tk 0) (gpu-prog-release-tickets! s.prog))
        (when (fx= rc 0)
          (gpu-prog-read-f32! s.prog s.b-y 0 y-out (fx* eb s.rows)))
        rc))))

(def (q2-eora-gpu-slab-close! (slab : q2-eora-gpu-slab)) => :void
  (using (s slab :- q2-eora-gpu-slab)
    (unless s.closed?
      (set! s.closed? #t)
      (for-each (lambda (bid) (when (fx>= bid 0) (gpu-prog-free-buf! s.prog bid))) (list s.b-q2 s.b-u s.b-v s.b-x s.b-y))))
  (void))

(def (coexistent-wavefront-governor-stats (gov : coexistent-wavefront-governor)) => :list
  (using (g gov :- coexistent-wavefront-governor)
    `((last-regime . ,g.last-regime) (last-target-mib . ,g.last-target-mib)
      (last-chunk-layers . ,g.last-chunk-layers) (last-ucap . ,g.last-ucap)
      (active-intent-id . ,g.active-intent-id) (active-clause-id . ,g.active-clause-id)
      (bit61-purges . ,g.bit61-purges) (bit63-advises . ,g.bit63-advises)
      (vsync-yields . ,g.vsync-yields) (max-cb-ms . ,g.max-cb-ms) (sync-calls . ,g.sync-calls))))
