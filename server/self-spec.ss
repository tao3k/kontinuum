;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Stage XVI-1 (ADR-0067): True-SMP Scheme Actor + SRFI-226 Delimited-Continuation
;;; Fiber & Algebraic Effect Handler Self-Speculation & Dynamic Depth Controller
;;; (`server/self-spec.ss`).
;;;   - Zero shared mutable FFI scratch: every actor/fiber owns an isolated
;;;     `spec-actor-ctx` (non-aliasing `pf-buf`, `acc-buf`, `dr-u32`, `dd-meta-u32`,
;;;     `dd-mg-f32`), enabling safe parallel True-SMP actor execution.
;;;   - Composable SRFI-226 Algebraic Effects (`'spec-lineage-propose`,
;;;     `'spec-coda-prefetch`, `'spec-coda-evict`, `'spec-slice-yield`):
;;;       * Overlaps Lane B `F_RDADVISE` cold Coda prefetch before verification and
;;;         post-retirement `MADV_DONTNEED` eviction after verification, amortizing
;;;         Rolling Coda I/O across all `1 + w` verified tokens (`5x` for `w=4`).
;;;       * Cooperatively yields via SRFI-226 delimited continuations so priority=1
;;;         hot short requests immediately interleave on Metal GPU without starving
;;;         behind multi-pass Looped `T=3` speculative waves.
;;;   - Native `:std/actor` (`proto:/kontinuum-spec-actor`) zero-hop actor supervision
;;;     with structured `:std/sync/completion` handshake and thread-joined shutdown.
;;; Typed AOT hot-path module (consumes POO-lowered snapshots): ZERO `Any`/`:t`, ZERO `(thread-sleep!`.

(import :std/actor
        :std/sync/atomic
        :std/sync/completion
        :std/sync/threads
        :tao3k/kontinuum/runtime/concurrency/atomic
        :tao3k/kontinuum/csrc/ffi-engine
        :tao3k/kontinuum/csrc/ffi-looped
        :tao3k/kontinuum/server/http-json
        :tao3k/kontinuum/server/serve-types
        :tao3k/kontinuum/server/spec-pipeline
        :tao3k/kontinuum/server/memory-governor
        :tao3k/kontinuum/server/spec-tree-actors
        :tao3k/kontinuum/server/draft-provider
        :tao3k/kontinuum/server/effect-handlers
        :tao3k/kontinuum/server/smp-executor
        :tao3k/kontinuum/server/layer-slice-continuation)

(export proto:/kontinuum-spec-actor
        (struct-out spec-actor-ctx)
        create-spec-actor-ctx
        configure-self-spec!
        self-spec-mode
        self-spec-window
        self-spec-margin
        self-spec-prob
        record-dynamic-depth-stats!
        compute-solo-lineage-cap
        remove-req-eq
        self-spec-target-passes
        self-spec-active-for-req?
        make-default-spec-effect-handlers
        commit-self-spec-tokens!
        record-coalesced-self-spec-wave!
        record-coalesced-t1-draft-step!
        record-multi-actor-fanout!
        record-lineage-zero-ms-hit!
        record-self-spec-req-stats!
        run-self-spec-step-with-ctx!
        run-self-spec-step!
        start-spec-actor!
        spec-actor-call-stats
        spec-actor-call-lineage-propose!
        spec-actor-call-lineage-propose-async!
        spec-actor-call-step!
        stop-spec-actor!
        ensure-spec-actor-pool!
        shutdown-spec-actor-pool!
        run-multi-actor-spec-batch!
        run-cooperative-spec-actor-wave!
        reset-self-spec-metrics!
        self-spec-health-payload
        self-spec-metrics)

(def proto:/kontinuum-spec-actor "/tao3k/kontinuum/spec-actor/v1")

(def %self-spec-mode "off")
(def %self-spec-margin 1.5)
(def %self-spec-prob 0.70)
(def %self-spec-window 1)
(def %self-spec-target-passes 3)

(def %ss-waves               (make-atomic-fxbox 0))
(def %ss-drafted             (make-atomic-fxbox 0))
(def %ss-accepted            (make-atomic-fxbox 0))
(def %ss-emitted             (make-atomic-fxbox 0))
(def %dd-t1-toks             (make-atomic-fxbox 0))
(def %dd-t3-toks             (make-atomic-fxbox 0))
(def %dd-escalations         (make-atomic-fxbox 0))
(def %ss-actor-waves         (make-atomic-fxbox 0))
(def %ss-fiber-yields        (make-atomic-fxbox 0))
(def %ss-coda-amortizations      (make-atomic-fxbox 0))
(def %ss-coda-amortized-rows     (make-atomic-fxbox 0))
(def %ss-lineage-zero-ms-waves   (make-atomic-fxbox 0))
(def %ss-lineage-zero-ms-drafts  (make-atomic-fxbox 0))
(def %ss-multi-actor-batches     (make-atomic-fxbox 0))
(def %ss-multi-actor-proposals   (make-atomic-fxbox 0))
(def %ss-coalesced-waves         (make-atomic-fxbox 0))
(def %ss-coalesced-rows          (make-atomic-fxbox 0))
(def %ss-coalesced-t1-steps      (make-atomic-fxbox 0))
(def %ss-next-actor-id           (make-fx-counter 1))

;; Supervised True-SMP `:std/actor` worker pool for concurrent multi-request fan-out.
(def %ss-pool-mu     (make-mutex 'kont-spec-actor-pool))
(def %ss-pool-peers  #f)
(def %ss-pool-ths    #f)
(def %ss-pool-size   0)

;;; Per-actor / per-fiber isolated scratch context (ZERO shared mutable buffers!).
(defstruct spec-actor-ctx
  ((actor-id           : :fixnum)
   pf-buf
   acc-buf
   dr-u32
   dd-meta-u32
   dd-mg-f32
   waves
   yields
   coda-amortizations)
  final: #t
  id: tao3k/kontinuum#spec-actor-ctx)

(def (create-spec-actor-ctx (actor-id : :fixnum := -1)) => spec-actor-ctx
  (let ((aid (if (fx>= actor-id 0)
               actor-id
               (fx-counter-add! %ss-next-actor-id 1))))
    (spec-actor-ctx
      aid
      (make-s32vector 16 0)
      (make-s32vector 18 0)
      (make-u32vector 1 0)
      (make-u32vector 2 0)
      (make-f32vector 1 0.0)
      (make-fx-counter 0)
      (make-fx-counter 0)
      (make-fx-counter 0))))

;; Default main-scheduler isolated context (used only by single-threaded
;; `run-self-spec-step!` callers; parallel actors always own their own ctx).
(def %default-spec-ctx (create-spec-actor-ctx 0))

(def (compute-solo-lineage-cap (is-ssm? : :boolean)
                               (budget-mb : :fixnum)
                               (max-batch : :fixnum))
  => :fixnum
  (let* ((row-cap (cond
                   ((not is-ssm?) 16)
                   ((and (fx> budget-mb 0) (fx<= budget-mb 4700)) 12)
                   (else 16)))
         (eff-b (fxmax 2 (fxmin (fxmax 2 max-batch) row-cap))))
    (fxmin 15 (fx- eff-b 1))))

(def (reset-self-spec-metrics!) => :void
  (atomic-fxbox-set! %ss-waves 0 (memory-order release))
  (atomic-fxbox-set! %ss-drafted 0 (memory-order release))
  (atomic-fxbox-set! %ss-accepted 0 (memory-order release))
  (atomic-fxbox-set! %ss-emitted 0 (memory-order release))
  (atomic-fxbox-set! %dd-t1-toks 0 (memory-order release))
  (atomic-fxbox-set! %dd-t3-toks 0 (memory-order release))
  (atomic-fxbox-set! %dd-escalations 0 (memory-order release))
  (atomic-fxbox-set! %ss-actor-waves 0 (memory-order release))
  (atomic-fxbox-set! %ss-fiber-yields 0 (memory-order release))
  (atomic-fxbox-set! %ss-coda-amortizations 0 (memory-order release))
  (atomic-fxbox-set! %ss-coda-amortized-rows 0 (memory-order release))
  (atomic-fxbox-set! %ss-lineage-zero-ms-waves 0 (memory-order release))
  (atomic-fxbox-set! %ss-lineage-zero-ms-drafts 0 (memory-order release))
  (atomic-fxbox-set! %ss-multi-actor-batches 0 (memory-order release))
  (atomic-fxbox-set! %ss-multi-actor-proposals 0 (memory-order release))
  (atomic-fxbox-set! %ss-coalesced-waves 0 (memory-order release))
  (atomic-fxbox-set! %ss-coalesced-rows 0 (memory-order release))
  (atomic-fxbox-set! %ss-coalesced-t1-steps 0 (memory-order release))
  (void))

(def (self-spec-window) => :fixnum %self-spec-window)
(def (self-spec-margin) => :flonum %self-spec-margin)
(def (self-spec-prob)   => :flonum %self-spec-prob)
(def (self-spec-target-passes) => :fixnum %self-spec-target-passes)

(def (record-dynamic-depth-stats! (n-t1 : :fixnum) (n-t3 : :fixnum) (n-esc : :fixnum)) => :void
  (let ((tot (fx+ n-t1 n-t3)))
    (when (fx> tot 0)
      (atomic-fxbox-fetch-add! %ss-waves 1 (memory-order relaxed))
      (atomic-fxbox-fetch-add! %ss-actor-waves 1 (memory-order relaxed))
      (atomic-fxbox-fetch-add! %ss-emitted tot (memory-order relaxed)))
    (when (fx> n-t1 0)
      (atomic-fxbox-fetch-add! %dd-t1-toks n-t1 (memory-order relaxed)))
    (when (fx> n-t3 0)
      (atomic-fxbox-fetch-add! %dd-t3-toks n-t3 (memory-order relaxed)))
    (when (fx> n-esc 0)
      (atomic-fxbox-fetch-add! %dd-escalations n-esc (memory-order relaxed))))
  (void))

(def (record-coalesced-self-spec-wave! (rows : :fixnum)) => :void
  (atomic-fxbox-fetch-add! %ss-coalesced-waves 1 (memory-order relaxed))
  (atomic-fxbox-fetch-add! %ss-coalesced-rows rows (memory-order relaxed))
  (void))

(def (record-coalesced-t1-draft-step!) => :void
  (atomic-fxbox-fetch-add! %ss-coalesced-t1-steps 1 (memory-order relaxed))
  (void))

(def (record-multi-actor-fanout! (proposals : :fixnum)) => :void
  (atomic-fxbox-fetch-add! %ss-multi-actor-batches 1 (memory-order relaxed))
  (when (fx> proposals 0)
    (atomic-fxbox-fetch-add! %ss-multi-actor-proposals proposals (memory-order relaxed)))
  (void))

(def (record-lineage-zero-ms-hit! (drafts : :fixnum)) => :void
  (when (fx> drafts 0)
    (atomic-fxbox-fetch-add! %ss-lineage-zero-ms-waves 1 (memory-order relaxed))
    (atomic-fxbox-fetch-add! %ss-lineage-zero-ms-drafts drafts (memory-order relaxed)))
  (void))

(def (record-self-spec-req-stats! (st : server-state) (dr : :fixnum) (hits : :fixnum) (acc : :fixnum)) => :void
  (using (s st :- server-state)
    (atomic-fxbox-fetch-add! %ss-waves 1 (memory-order relaxed))
    (atomic-fxbox-fetch-add! %ss-actor-waves 1 (memory-order relaxed))
    (atomic-fxbox-fetch-add! %ss-drafted dr (memory-order relaxed))
    (atomic-fxbox-fetch-add! %ss-accepted hits (memory-order relaxed))
    (atomic-fxbox-fetch-add! %ss-emitted acc (memory-order relaxed))
    (atomic-fxbox-fetch-add! s.spec-passes-t 1 (memory-order relaxed))
    (atomic-fxbox-fetch-add! s.spec-drafted-t dr (memory-order relaxed))
    (atomic-fxbox-fetch-add! s.spec-accepted-t hits (memory-order relaxed)))
  (void))

(def (configure-self-spec! (mode : :string) (margin : :flonum) (prob : :flonum)
                           (window : :fixnum) (target-passes : :fixnum))
  => :void
  (set! %self-spec-mode mode)
  (set! %self-spec-margin margin)
  (set! %self-spec-prob prob)
  (set! %self-spec-window (fxmax 1 (fxmin 8 window)))
  (set! %self-spec-target-passes (fxmax 1 target-passes))
  (void))

(def (self-spec-mode)
  => :string
  %self-spec-mode)

(def (self-spec-enabled?)
  => :boolean
  (or (string=? %self-spec-mode "looped")
      (string=? %self-spec-mode "dynamic")
      (string=? %self-spec-mode "tree")))

(def (self-spec-active-for-req? (st : server-state) (req : gen-req))
  => :boolean
  (and (self-spec-enabled?)
       (using ((s st :- server-state)
               (r req :- gen-req))
         (and (fx>= r.prefill-pos r.plen)
              (not r.contract)
              (not r.dfa)
              (not r.bitset)
              (not (req-needs-host-sampler? r))
              (null? r.stop-seqs)
              (or (string=? %self-spec-mode "tree")
                  (fx> (c-kont-model-loop-max-passes s.model) 1))))))

(def (%propose-lineage-into-ctx! (req : gen-req) (max-w : :fixnum) (ctx : spec-actor-ctx))
  => :fixnum
  (if (fx<= max-w 0)
    0
    (using (c ctx :- spec-actor-ctx)
      (let-values (((hbuf hlen) (get-req-history-s32! req)))
        (let* ((lp   (ensure-lineage-pool!))
               (lkey (req-lineage-key req))
               (n    (c-kont-lineage-pool-propose-ngram-s32
                       lp lkey hbuf hlen max-w 2 c.pf-buf)))
          (if (fx> n 0) n 0))))))

(def (commit-self-spec-tokens! (st : server-state) (req : gen-req)
                               (ctx : spec-actor-ctx)
                               (n-toks : :fixnum) (eos : :fixnum))
  => :symbol
  (using ((s st :- server-state)
          (r req :- gen-req)
          (c ctx :- spec-actor-ctx))
    (let lp ((i 0 :- :fixnum))
      => :symbol
      (if (fx>= i n-toks)
        'continue
        (let ((nt (s32vector-ref c.acc-buf i)))
          (if (fx= nt eos)
            'stop
            (begin
              (set! r.gen-ids (cons nt r.gen-ids))
              (set! r.last-tok nt)
              (set! r.decode-step (fx+ r.decode-step 1))
              (when r.stream?
                (smp-post-emit-token! s r nt))
              (if (fx>= r.decode-step r.max-tokens)
                'length
                (lp (fx+ i 1))))))))))

;;; Build the canonical SRFI-226 algebraic effect handler table for speculative
;;; & dynamic-depth waves:
;;;   - `'spec-lineage-propose`: runs Lineage n-gram proposal into per-actor `ctx.pf-buf`.
;;;   - `'spec-coda-prefetch`:   dispatches Lane B `F_RDADVISE` lookahead on cold Coda.
;;;   - `'spec-coda-evict`:      dispatches Lane B `MADV_DONTNEED` after wave retirement.
;;;   - `'spec-slice-yield`:     awaits optional prefetch completion & runs `on-yield-fn`.
(def (%build-spec-effect-handlers (on-yield-fn : :procedure))
  (make-effect-handler-table
    (cons 'spec-lineage-propose
          (smp-exec-tail-handler
            (lambda (payload)
              (%propose-lineage-into-ctx!
                (:- (vector-ref payload 0) gen-req)
                (:- (vector-ref payload 1) :fixnum)
                (:- (vector-ref payload 2) spec-actor-ctx)))))
    (cons 'spec-coda-prefetch
          (smp-exec-tail-handler
            (lambda (payload)
              (submit-cold-layer-prefetch!
                (vector-ref payload 0)
                (:- (vector-ref payload 1) :fixnum)
                (:- (vector-ref payload 2) :fixnum)))))
    (cons 'spec-coda-evict
          (smp-exec-tail-handler
            (lambda (payload)
              (let ((comp (submit-cold-layer-evict!
                            (vector-ref payload 0)
                            (:- (vector-ref payload 1) :fixnum)
                            (:- (vector-ref payload 2) :fixnum))))
                (when (Completion? comp)
                  (completion-wait! comp))
                'evicted))))
    (cons 'spec-slice-yield
          (smp-exec-tail-handler
            (lambda (payload)
              (atomic-fxbox-fetch-add! %ss-fiber-yields 1 (memory-order relaxed))
              (on-yield-fn payload)
              'resumed)))))

(def %default-spec-effect-table (%build-spec-effect-handlers void))

(def (make-default-spec-effect-handlers (on-yield-fn : :procedure := void))
  (if (eq? on-yield-fn void)
    %default-spec-effect-table
    (%build-spec-effect-handlers on-yield-fn)))

;;; Execute one self-speculation or dynamic-depth wave using ONLY the isolated
;;; `ctx : spec-actor-ctx` and declarative SRFI-226 algebraic effects.
(def (run-self-spec-step-with-ctx! (st : server-state)
                                   (req : gen-req)
                                   (eos : :fixnum)
                                   (ctx : spec-actor-ctx)
                                   (pre-pf-len : :fixnum := -1)
                                   (pre-pf-buf #f)
                                   (manage-coda? : :boolean := #t))
  => :symbol
  (using ((s st :- server-state)
          (r req :- gen-req)
          (c ctx :- spec-actor-ctx))
    (let* ((cur-pos  (fx+ r.plen r.decode-step -1))
           (rem-room (fxmax 0 (fx- s.max-seq-len cur-pos 1)))
           (rem-gen  (fxmax 0 (fx- r.max-tokens r.decode-step 1)))
           (rem-cap  (fxmin rem-room rem-gen))
           (det      s.deterministic-gemm)
           (n-layers (c-kont-model-n-layers s.model))
           (cuts     (if manage-coda? (active-layer-slice-cuts s.model s.engine) '()))
           (has-coda? (and manage-coda? (pair? cuts) (fx> (:- (car cuts) :fixnum) 0)
                           (fx< (:- (car cuts) :fixnum) n-layers)))
           (coda-lo  (if has-coda? (:- (car cuts) :fixnum) 0)))
      (cond
       ((req-cancelled-now? r) 'cancelled)
       ((and r.deadline-ms (>= (now-ms) r.deadline-ms)) 'timeout)
       ((or (fx>= cur-pos s.max-seq-len) (not r.seq)) 'length)
       ((string=? %self-spec-mode "tree")
        ;; Stage XXI-2 (ADR-0071 Step 2): Pluggable `DraftProvider` chain
        ;; (`LineageSuffix` -> `ExternalTinyDraft`/`MTPHead` -> cold `SelfSpecTopKTree`)
        ;; replacing the legacy Lineage-only cold stub, with exact draft count (BUG E fix).
        (let ((max-w (fxmin 7 (fxmax 0 (fxmin %self-spec-window rem-cap)))))
          (let-values (((f nb exact-dr _prov-id)
                        (draft-provider-propose-frontier! st req cur-pos max-w eos det 3)))
            (let* ((max-d (spec-tree-finalize! f))
                   (_ (try-perform! 'spec-tree-ready (cons nb max-d) (lambda () #f)))
                   (pf-comp (if has-coda?
                              (try-perform! 'spec-coda-prefetch (vector s.engine coda-lo n-layers)
                                            (lambda () (submit-cold-layer-prefetch! s.engine coda-lo n-layers)))
                              #f))
                   (_ (begin
                        (fx-counter-add! c.yields 1)
                        (try-perform! 'spec-slice-yield
                                      (vector c.actor-id 'tree-pre-verify cur-pos exact-dr pf-comp)
                                      (lambda () 'inline))))
                   (t0 (now-s)))
              (let-values (((acc _win _lin)
                            (spec-tree-verify-frontier! s.engine s.bctx r.seq cur-pos f det c.acc-buf)))
                (let ((ms (* (- (now-s) t0) 1000.0)))
                  (when (Completion? pf-comp) (completion-wait! pf-comp))
                  (when has-coda?
                    (try-perform! 'spec-coda-evict (vector s.engine coda-lo n-layers)
                                  (lambda ()
                                    (let ((ev (submit-cold-layer-evict! s.engine coda-lo n-layers)))
                                      (when (Completion? ev) (completion-wait! ev))
                                      'evicted))))
                  (set! r.spec-verify-ms (+ r.spec-verify-ms ms))
                  (if (fx< acc 1)
                    'oom
                    (let ((hits (fxmax 0 (fx- acc 1))))
                      ;; BUG E fix: record exact proposed draft node count (`0` on root-only).
                      (record-self-spec-req-stats! st exact-dr hits acc)
                      (let ((res (commit-self-spec-tokens! st req ctx acc eos)))
                        (when (fx>= acc 2) (publish-recent-verified-slice! r (fx+ acc 2)))
                        (when (eq? res 'continue) (maybe-publish-stream-chunk! r))
                        res)))))))))
       ((string=? %self-spec-mode "dynamic")
        (let* ((win (fxmin %self-spec-window (fxmax 1 (fx+ rem-cap 1))))
               (pf-comp
                (if has-coda?
                  (try-perform! 'spec-coda-prefetch (vector s.engine coda-lo n-layers)
                                (lambda () (submit-cold-layer-prefetch! s.engine coda-lo n-layers)))
                  #f))
               (_ (begin
                    (fx-counter-add! c.yields 1)
                    (try-perform! 'spec-slice-yield
                                  (vector c.actor-id 'dynamic-pre cur-pos win pf-comp)
                                  (lambda () 'inline))))
               (t0 (now-s))
               (dn (c-kont-engine-dynamic-depth-s32
                     s.engine s.bctx r.seq cur-pos r.last-tok
                     %self-spec-target-passes win %self-spec-margin %self-spec-prob
                     det c.acc-buf c.dd-meta-u32 c.dd-mg-f32))
               (ms (* (- (now-s) t0) 1000.0)))
          (when (Completion? pf-comp)
            (completion-wait! pf-comp))
          (when has-coda?
            (fx-counter-add! c.coda-amortizations 1)
            (atomic-fxbox-fetch-add! %ss-coda-amortizations 1 (memory-order relaxed))
            (atomic-fxbox-fetch-add! %ss-coda-amortized-rows (fxmax 1 dn) (memory-order relaxed))
            (try-perform! 'spec-coda-evict (vector s.engine coda-lo n-layers)
                          (lambda ()
                            (let ((ev (submit-cold-layer-evict! s.engine coda-lo n-layers)))
                              (when (Completion? ev) (completion-wait! ev))
                              'evicted))))
          (set! r.decode-ms (+ r.decode-ms ms))
          (if (fx< dn 1)
            'oom
            (let ((esc (u32vector-ref c.dd-meta-u32 1)))
              (fx-counter-add! c.waves 1)
              (atomic-fxbox-fetch-add! %ss-waves 1 (memory-order relaxed))
              (atomic-fxbox-fetch-add! %ss-actor-waves 1 (memory-order relaxed))
              (atomic-fxbox-fetch-add! %ss-emitted dn (memory-order relaxed))
              (if (fx> esc 0)
                (begin
                  (atomic-fxbox-fetch-add! %dd-escalations 1 (memory-order relaxed))
                  (atomic-fxbox-fetch-add! %dd-t3-toks dn (memory-order relaxed)))
                (atomic-fxbox-fetch-add! %dd-t1-toks dn (memory-order relaxed)))
              (let ((res (commit-self-spec-tokens! st req ctx dn eos)))
                (when (eq? res 'continue)
                  (maybe-publish-stream-chunk! r))
                res)))))
       (else
        ;; Mode "looped": Hybrid Lineage n-gram + lossless T=1 -> T=target self-speculation
        ;; with Stage XVIII-1 / XIX 0-ms Lineage AMX tile-filling escalation (`W -> 11` for
        ;; `B=12` under <=4.5 GB, `W -> 15` for `B=16` full `16x32` CLUT AMX on >=5.0 GB /
        ;; unbounded; cold `T=1` drafts strictly remain at `%self-spec-window`).
        (let* ((max-w (fxmin (fxmax 1 %self-spec-window) rem-cap))
               (is-ssm? (fx= (c-kont-model-state-kind s.model) 2))
               (solo-cap (compute-solo-lineage-cap is-ssm? (memory-governor-budget-mb) s.max-batch))
               (lin-w (fxmin solo-cap rem-cap))
               (pf-len
                (cond
                 ((fx>= pre-pf-len 0)
                  (let ((clamped (fxmin pre-pf-len lin-w)))
                    (when (and pre-pf-buf (fx> clamped 0))
                      (let cp ((i 0))
                        (when (fx< i clamped)
                          (s32vector-set! c.pf-buf i (s32vector-ref pre-pf-buf i))
                          (cp (fx+ i 1)))))
                    clamped))
                 ((fx> lin-w 0)
                  (:- (try-perform! 'spec-lineage-propose (vector req lin-w ctx)
                                    (lambda () (%propose-lineage-into-ctx! req lin-w ctx)))
                      :fixnum))
                 (else 0)))
               (eff-draft-w (if (fx> pf-len 0)
                              (fxmin solo-cap (fxmax max-w pf-len))
                              (fxmin 7 max-w)))
               (_ (when (fx> pf-len 0)
                    (atomic-fxbox-fetch-add! %ss-lineage-zero-ms-waves 1 (memory-order relaxed))
                    (atomic-fxbox-fetch-add! %ss-lineage-zero-ms-drafts pf-len (memory-order relaxed))))
               (pf-comp
                (if has-coda?
                  (try-perform! 'spec-coda-prefetch (vector s.engine coda-lo n-layers)
                                (lambda () (submit-cold-layer-prefetch! s.engine coda-lo n-layers)))
                  #f))
               (_ (begin
                    (fx-counter-add! c.yields 1)
                    (try-perform! 'spec-slice-yield
                                  (vector c.actor-id 'looped-pre-verify cur-pos eff-draft-w pf-comp)
                                  (lambda () 'inline))))
               (t0 (now-s))
               (acc (c-kont-engine-looped-self-spec-s32
                      s.engine s.bctx r.seq cur-pos r.last-tok
                      1 eff-draft-w %self-spec-margin
                      c.pf-buf pf-len det c.acc-buf c.dr-u32))
               (ms (* (- (now-s) t0) 1000.0)))
          (when (Completion? pf-comp)
            (completion-wait! pf-comp))
          (when has-coda?
            (let ((amort-rows (fx+ 1 eff-draft-w)))
              (fx-counter-add! c.coda-amortizations 1)
              (atomic-fxbox-fetch-add! %ss-coda-amortizations 1 (memory-order relaxed))
              (atomic-fxbox-fetch-add! %ss-coda-amortized-rows amort-rows (memory-order relaxed))
              (try-perform! 'spec-coda-evict (vector s.engine coda-lo n-layers)
                            (lambda ()
                              (let ((ev (submit-cold-layer-evict! s.engine coda-lo n-layers)))
                                (when (Completion? ev) (completion-wait! ev))
                                'evicted)))))
          (set! r.spec-verify-ms (+ r.spec-verify-ms ms))
          (if (fx< acc 1)
            'oom
            (let ((dr   (u32vector-ref c.dr-u32 0))
                  (hits (fxmax 0 (fx- acc 1))))
              (fx-counter-add! c.waves 1)
              (atomic-fxbox-fetch-add! %ss-waves 1 (memory-order relaxed))
              (atomic-fxbox-fetch-add! %ss-actor-waves 1 (memory-order relaxed))
              (atomic-fxbox-fetch-add! %ss-drafted dr (memory-order relaxed))
              (atomic-fxbox-fetch-add! %ss-accepted hits (memory-order relaxed))
              (atomic-fxbox-fetch-add! %ss-emitted acc (memory-order relaxed))
              (atomic-fxbox-fetch-add! s.spec-passes-t 1 (memory-order relaxed))
              (atomic-fxbox-fetch-add! s.spec-drafted-t dr (memory-order relaxed))
              (atomic-fxbox-fetch-add! s.spec-accepted-t hits (memory-order relaxed))
              (let ((res (commit-self-spec-tokens! st req ctx acc eos))
                    (full-replay? (and (fx> pf-len 0) (fx= hits pf-len))))
                ;; Avoid polluting the Lineage bigram ring with redundant short `-1`-delimited
                ;; fragments on 100%-accepted warm replay waves (full trajectory already cached).
                (unless full-replay?
                  (when (fx<= r.decode-step (fxmax 8 acc))
                    (publish-prompt-gen-seam! r (fxmax 8 acc)))
                  (when (fx>= acc 2)
                    (publish-recent-verified-slice! r (fx+ acc 2)))
                  (when (eq? res 'continue)
                    (maybe-publish-stream-chunk! r)))
                res)))))))))

(def (run-self-spec-step! (st : server-state) (req : gen-req) (eos : :fixnum))
  => :symbol
  (if (effect-handler-installed? 'spec-slice-yield)
    (run-self-spec-step-with-ctx! st req eos %default-spec-ctx)
    (:- (smp-exec-with-effect-handlers
          (make-default-spec-effect-handlers)
          (lambda () (run-self-spec-step-with-ctx! st req eos %default-spec-ctx))
          'kont-self-spec-effect)
        :symbol)))

;;; =========================================================================
;;; True-SMP Gerbil `:std/actor` Spec-Slice Worker (`proto:/kontinuum-spec-actor`)
;;; =========================================================================

;;; Start a dedicated True-SMP `:std/actor` worker owning an isolated `spec-actor-ctx`.
;;; Returns `(values peer thread)` so callers can cleanly `stop-spec-actor!`.
(def (start-spec-actor! (actor-name : :symbol := 'kont-spec-actor))
  (let* ((ctx         (create-spec-actor-ctx))
         (ready-compl (make-completion 'spec-actor-ready))
         (th
          (spawn/name actor-name
            (lambda ()
              (completion-try-post! ready-compl #t)
              (let serve ()
                (<- protocol: proto:/kontinuum-spec-actor
                    (['stats]
                     (using (c ctx :- spec-actor-ctx)
                       (--> (hash ("actor_id"           c.actor-id)
                                  ("waves"              (fx-counter-ref c.waves))
                                  ("yields"             (fx-counter-ref c.yields))
                                  ("coda_amortizations" (fx-counter-ref c.coda-amortizations)))))
                     (serve))
                    (['propose-lineage req max-w]
                     (let* ((r (:- req gen-req))
                            (w (:- max-w :fixnum))
                            (n (%propose-lineage-into-ctx! r w ctx))
                            (out (make-s32vector n 0)))
                       (using (c ctx :- spec-actor-ctx)
                         (let cp ((i 0))
                           (when (fx< i n)
                             (s32vector-set! out i (s32vector-ref c.pf-buf i))
                             (cp (fx+ i 1)))))
                       (--> (cons n out)))
                     (serve))
                    (['step st req eos]
                     (let ((res
                            (smp-exec-with-effect-handlers
                              (make-default-spec-effect-handlers)
                              (lambda ()
                                (run-self-spec-step-with-ctx!
                                  (:- st server-state)
                                  (:- req gen-req)
                                  (:- eos :fixnum)
                                  ctx))
                              'kont-actor-spec-effect)))
                       (--> res))
                     (serve))
                    ('stop
                     (--> 'stopped))))))))
    (completion-wait! ready-compl)
    (values (LocalActor th) th)))

(def (spec-actor-call-stats (peer : Peer))
  (actor-call peer ['stats] proto:/kontinuum-spec-actor timeout: 10.0))

(def (spec-actor-call-lineage-propose! (peer : Peer) (req : gen-req) (max-w : :fixnum))
  (actor-call peer ['propose-lineage req max-w] proto:/kontinuum-spec-actor timeout: 10.0))

(def (spec-actor-call-lineage-propose-async! (peer : Peer) (req : gen-req) (max-w : :fixnum))
  => Completion
  (actor-call-async peer ['propose-lineage req max-w] proto:/kontinuum-spec-actor timeout: 10.0))

(def (spec-actor-call-step! (peer : Peer) (st : server-state) (req : gen-req) (eos : :fixnum))
  => :symbol
  (:- (actor-call peer ['step st req eos] proto:/kontinuum-spec-actor timeout: 60.0) :symbol))

(def (stop-spec-actor! (peer : Peer) th) => :void
  (with-catch void (lambda () (actor-call peer 'stop proto:/kontinuum-spec-actor timeout: 5.0)))
  (when (thread? th)
    (with-catch void (lambda () (thread-join! th))))
  (void))

;;; Lazily initialize a supervised True-SMP pool of `n` `:std/actor` Spec-Slice
;;; workers, each owning a strictly isolated `spec-actor-ctx`.
(def (ensure-spec-actor-pool! (n-workers : :fixnum := 4))
  (mutex-lock! %ss-pool-mu)
  (let ((n (fxmax 1 (fxmin 8 n-workers))))
    (if (and %ss-pool-peers (fx>= %ss-pool-size n))
      (let ((ps %ss-pool-peers))
        (mutex-unlock! %ss-pool-mu)
        ps)
      (let* ((old-peers %ss-pool-peers)
             (old-ths   %ss-pool-ths)
             (old-sz    (if (and old-peers old-ths) %ss-pool-size 0))
             (peers     (make-vector n #f))
             (ths       (make-vector n #f)))
        (let cp ((i 0))
          (when (fx< i old-sz)
            (vector-set! peers i (vector-ref old-peers i))
            (vector-set! ths   i (vector-ref old-ths   i))
            (cp (fx+ i 1))))
        (let lp ((i old-sz))
          (when (fx< i n)
            (let-values (((p th) (start-spec-actor! 'kont-spec-pool-actor)))
              (vector-set! peers i p)
              (vector-set! ths i th))
            (lp (fx+ i 1))))
        (set! %ss-pool-peers peers)
        (set! %ss-pool-ths ths)
        (set! %ss-pool-size n)
        (mutex-unlock! %ss-pool-mu)
        peers))))

(def (shutdown-spec-actor-pool!) => :void
  (mutex-lock! %ss-pool-mu)
  (let ((ps %ss-pool-peers)
        (ts %ss-pool-ths)
        (sz %ss-pool-size))
    (set! %ss-pool-peers #f)
    (set! %ss-pool-ths #f)
    (set! %ss-pool-size 0)
    (mutex-unlock! %ss-pool-mu)
    (when (and ps ts (fx> sz 0))
      (let lp ((i 0))
        (when (fx< i sz)
          (let ((p (vector-ref ps i))
                (t (vector-ref ts i)))
            (when p (stop-spec-actor! p t)))
          (lp (fx+ i 1))))))
  (void))

(def (remove-req-eq (target : gen-req) (xs : :list))
  => :list
  (let lp ((cur xs) (acc '()))
    (cond
      ((null? cur) (reverse acc))
      ((eq? (car cur) target) (lp (cdr cur) acc))
      (else (lp (cdr cur) (cons (car cur) acc))))))

;;; True-SMP Multi-Actor Concurrent `Looped T=3` Self-Spec / Dynamic-Depth Batch Driver:
;;;   1. Fans out parallel `:std/actor` async Lineage proposals across the supervised
;;;      True-SMP actor pool (`actor-call-async`, zero `(thread-sleep!`).
;;;   2. Executes each request's Spec-Slice step inside `with-effect-handlers` using
;;;      its pre-proposed Lineage drafts and isolated context, cleanly finishing any
;;;      completed requests and returning the updated `active` list.
(def (run-multi-actor-spec-batch! (st : server-state)
                                  (elig : :list)
                                  (active : :list)
                                  (eos : :fixnum)
                                  (finish-fn : :procedure))
  => :list
  (using (s st :- server-state)
    (let* ((n (length elig))
           (peers (ensure-spec-actor-pool! (fxmin 4 (fxmax 1 n))))
           (psz   (vector-length peers))
           (looped? (string=? %self-spec-mode "looped"))
           (comps (make-vector n #f))
           (reqs  (list->vector elig))
           (n-layers (c-kont-model-n-layers s.model))
           (cuts     (active-layer-slice-cuts s.model s.engine))
           (has-wave-coda? (and (fx>= n 2) (pair? cuts)
                                (fx> (:- (car cuts) :fixnum) 0)
                                (fx< (:- (car cuts) :fixnum) n-layers)))
           (coda-lo  (if has-wave-coda? (:- (car cuts) :fixnum) 0))
           ;; Wave-level async Lane-B Coda prefetch: overlaps with BOTH parallel
           ;; `:std/actor` Lineage proposals AND Request #0's 72-layer Prelude+3xCore!
           (wave-pf-comp (if has-wave-coda?
                           (submit-cold-layer-prefetch! s.engine coda-lo n-layers)
                           #f))
           (wave-rows 0))
      (atomic-fxbox-fetch-add! %ss-multi-actor-batches 1 (memory-order relaxed))
      ;; Phase 1: Fan out parallel True-SMP `:std/actor` async Lineage proposals!
      (when looped?
        (let* ((is-ssm? (fx= (c-kont-model-state-kind s.model) 2))
               (solo-cap (compute-solo-lineage-cap is-ssm? (memory-governor-budget-mb) s.max-batch)))
          (let fan ((i 0))
            (when (fx< i n)
              (let* ((r (:- (vector-ref reqs i) gen-req))
                     (cur-pos (using (rq r :- gen-req) (fx+ rq.plen rq.decode-step -1)))
                     (rem-cap (using (rq r :- gen-req)
                                (fxmin (fxmax 0 (fx- s.max-seq-len cur-pos 1))
                                       (fxmax 0 (fx- rq.max-tokens rq.decode-step 1)))))
                     (lin-w (fxmin solo-cap rem-cap)))
                (set! wave-rows (fx+ wave-rows (fx+ 1 lin-w)))
                (when (fx> lin-w 0)
                  (atomic-fxbox-fetch-add! %ss-multi-actor-proposals 1 (memory-order relaxed))
                  (vector-set! comps i
                    (spec-actor-call-lineage-propose-async!
                      (:- (vector-ref peers (fxmodulo i psz)) Peer) r lin-w))))
              (fan (fx+ i 1))))))
      ;; Phase 2: Collect parallel actor completions & run cooperative SRFI-226 Spec-Slice
      ;; steps sharing ONE resident Coda window across all `R` concurrent requests!
      (try
        (let lp ((i 0 :- :fixnum) (act active :- :list))
          => :list
          (if (fx>= i n)
            act
            (let* ((r    (:- (vector-ref reqs i) gen-req))
                   (comp (vector-ref comps i))
                   (pr   (if (Completion? comp)
                           (with-catch (lambda (_e) #f) (lambda () (completion-wait! comp)))
                           #f))
                   (plen (if (and (pair? pr) (fixnum? (car pr))) (:- (car pr) :fixnum) -1))
                   (pbuf (if (pair? pr) (cdr pr) #f))
                   (st-sym
                    (:- (smp-exec-with-effect-handlers
                          (make-default-spec-effect-handlers)
                          (lambda ()
                            (run-self-spec-step-with-ctx!
                              st r eos %default-spec-ctx plen pbuf (not has-wave-coda?)))
                          'kont-multi-actor-spec-effect)
                        :symbol)))
              (if (eq? st-sym 'continue)
                (lp (fx+ i 1) act)
                (begin
                  (finish-fn st r st-sym)
                  (lp (fx+ i 1) (remove-req-eq r act)))))))
        (finally
          (when (Completion? wave-pf-comp)
            (completion-wait! wave-pf-comp))
          (when has-wave-coda?
            (atomic-fxbox-fetch-add! %ss-coda-amortizations 1 (memory-order relaxed))
            (atomic-fxbox-fetch-add! %ss-coda-amortized-rows (fxmax n wave-rows) (memory-order relaxed))
            (let ((ev (submit-cold-layer-evict! s.engine coda-lo n-layers)))
              (when (Completion? ev) (completion-wait! ev)))))))))

;;; Cooperative Hot+Spec-Slice SRFI-226 Fiber Wave Driver:
;;; Runs a speculative/dynamic-depth thunk inside `with-effect-handlers` while
;;; interleaving priority=1 `hot-thunks` directly on every `'spec-slice-yield`
;;; effect so short hot requests NEVER starve behind long Looped `T=3` waves!
(def (run-cooperative-spec-actor-wave! (sched : kont-fiber-scheduler)
                                       (spec-thunk : :procedure)
                                       (hot-thunks : :list))
  (let* ((pending-hot hot-thunks)
         (hot-results '())
         (interleaves 0)
         (run-one-hot!
          (lambda ()
            (when (pair? pending-hot)
              (let ((ht (:- (car pending-hot) :procedure)))
                (set! pending-hot (cdr pending-hot))
                (let-values (((hst hval) (smp-exec-run-fiber! sched 1 ht)))
                  (unless (eq? hst 'done)
                    (error "Hot priority=1 fiber unexpectedly suspended during spec-slice" hst))
                  (set! hot-results (cons hval hot-results))
                  (set! interleaves (fx+ interleaves 1)))))))
         (handlers (make-default-spec-effect-handlers (lambda (_pay) (run-one-hot!))))
         (spec-res (smp-exec-with-effect-handlers handlers spec-thunk 'kont-coop-spec-actor)))
    (let drain ()
      (when (pair? pending-hot)
        (run-one-hot!)
        (drain)))
    (values spec-res (reverse hot-results) interleaves)))

(def (self-spec-health-payload model)
  (hash ("mode" %self-spec-mode)
        ("has_mtp_head" (and model (= (c-kont-model-has-mtp-head model) 1)))
        ("loop_passes" (if model (c-kont-model-loop-passes model) 1))
        ("loop_max_passes" (if model (c-kont-model-loop-max-passes model) 1))
        ("margin_thresh" %self-spec-margin)
        ("prob_thresh" %self-spec-prob)
        ("window" %self-spec-window)
        ("actor_isolated_ctx" #t)))

(def (self-spec-metrics)
  (hash ("mode" %self-spec-mode)
        ("waves" (atomic-fxbox-ref %ss-waves (memory-order acquire)))
        ("actor_waves" (atomic-fxbox-ref %ss-actor-waves (memory-order acquire)))
        ("fiber_yields" (atomic-fxbox-ref %ss-fiber-yields (memory-order acquire)))
        ("coda_amortizations" (atomic-fxbox-ref %ss-coda-amortizations (memory-order acquire)))
        ("coda_amortized_rows" (atomic-fxbox-ref %ss-coda-amortized-rows (memory-order acquire)))
        ("lineage_zero_ms_waves" (atomic-fxbox-ref %ss-lineage-zero-ms-waves (memory-order acquire)))
        ("lineage_zero_ms_drafts" (atomic-fxbox-ref %ss-lineage-zero-ms-drafts (memory-order acquire)))
        ("multi_actor_batches" (atomic-fxbox-ref %ss-multi-actor-batches (memory-order acquire)))
        ("multi_actor_proposals" (atomic-fxbox-ref %ss-multi-actor-proposals (memory-order acquire)))
        ("coalesced_multi_actor_waves" (atomic-fxbox-ref %ss-coalesced-waves (memory-order acquire)))
        ("coalesced_multi_actor_rows" (atomic-fxbox-ref %ss-coalesced-rows (memory-order acquire)))
        ("coalesced_t1_draft_steps" (atomic-fxbox-ref %ss-coalesced-t1-steps (memory-order acquire)))
        ("actor_pool_size" %ss-pool-size)
        ("drafted_tokens" (atomic-fxbox-ref %ss-drafted (memory-order acquire)))
        ("accepted_tokens" (atomic-fxbox-ref %ss-accepted (memory-order acquire)))
        ("emitted_tokens" (atomic-fxbox-ref %ss-emitted (memory-order acquire)))
        ("dynamic_t1_tokens" (atomic-fxbox-ref %dd-t1-toks (memory-order acquire)))
        ("dynamic_t3_tokens" (atomic-fxbox-ref %dd-t3-toks (memory-order acquire)))
        ("dynamic_escalations" (atomic-fxbox-ref %dd-escalations (memory-order acquire)))))
