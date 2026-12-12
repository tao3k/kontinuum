;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Stage XXI-3 (ADR-0071 Pillar II Completion): Stateful `ExternalTinyDraft`
;;; Speculative Model Provider (`server/speculative-plane/external-draft.ss`).
;;;
;;; Plugs directly into `server/speculative-plane/draft-provider.ss` Tier 2 via
;;; `register-external-draft-provider!` (zero changes to verification semantics):
;;;   - Fail-closed vocab & EOS compatibility guard
;;;     (`Step3ExternalDraftAndQ8SpecTree.lean` Thm 1): rejects zero/mismatched
;;;     vocab (e.g. Qwen2.5 `151936` vs Qwen3.5 `248320`) or conflicting EOS IDs.
;;;   - Per-request incremental LCP KV prefix sync & block rollback
;;;     (`Step3ExternalDraftAndQ8SpecTree.lean` Thm 2): never re-prefills the
;;;     prompt or recomputes already-accepted draft tokens on attention drafts;
;;;     on Hybrid-SSM drafts, strictly holds `base-seq` at accepted `cur_pos`
;;;     and drafts on O(1) COW forks released in `dynamic-wind`.
;;;   - Supports both linear greedy (`branch-k = 1`, lowest single-stream overhead)
;;;     and coalesced top-K branching trees (`branch-k = 2..4` via
;;;     `c-kont-engine-row-topk-s32`).
;;;   - Strictly zero sequence/fork leaks (`release-external-draft-req!` called
;;;     from `finish-req!` in `server/continuation-plane/rollback-engine.ss` + `shutdown-external-draft!`).
;;;
;;; Typed AOT hot-path module (consumes POO-lowered snapshots): ZERO `Any`/`:t`, ZERO `(thread-sleep!`.

(import :gerbil/runtime/thread
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-wave-runtime
        :tao3k/kontinuum/runtime/emmu-kv/dtype-cluster-sampler
        (only-in :tao3k/kontinuum/runtime/emmu-kv/platform-catalog probe-model-format-kind)
        :std/sync/atomic
        :std/sync/completion
        :std/sync/threads
        :std/actor
        :tao3k/kontinuum/runtime/decode/speculative-draft-engine
        :tao3k/kontinuum/runtime/residency/vm-residency-governor
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-arena-runtime
        :tao3k/kontinuum/server/http-plane/http-json
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/runtime/emmu-kv/features/lineage-session/session
        :tao3k/kontinuum/runtime/residency/features/spec-tree-actors/actors
        :tao3k/kontinuum/server/epistemic-plane/dag-compiler
        :tao3k/kontinuum/server/speculative-plane/draft-provider)

(export external-draft-compatible?
        external-draft-active?
        adaptive-draft-step
        attach-external-draft-model!
        attach-external-draft-handle!
        record-external-draft-feedback!
        release-external-draft-req!
        shutdown-external-draft!
        external-draft-telemetry
        reset-external-draft-metrics!)

(defstruct ext-draft-req
  (seq                          ;; kont_seq_t*
   (cached          : :vector)  ;; cached token IDs written into `seq` at [0..len)
   (len             : :fixnum)
   (ewma-acc-bp     : :fixnum)  ;; 0..10000 acceptance EWMA (init 5000)
   (cooldown        : :fixnum)  ;; remaining waves to skip (0..4)
   (just-exited-cd? : :boolean) ;; #t once after cooldown decrements 1 -> 0
   (draft-step-ms   : :flonum)  ;; EWMA ms per draft step
   (target-wave-ms  : :flonum)  ;; EWMA ms per target verify wave
   (last-drafted    : :fixnum)) ;; drafted nodes on most recent wave
  final: #t)

(defstruct ext-draft-ctx
  (owner-th                     ;; single-owner :std/actor thread serializing engine/bctx/reqs
   prov-gen-box                 ;; atomic-fxbox: 0=pending, >0=registered pgen, -1=destroyed
   (label          : :string)
   model                        ;; kont_model_t*
   arena                        ;; kont_arena_t*
   engine                       ;; kont_engine_t*
   bctx                         ;; kont_batch_ctx_t*
   (owns-model?    : :boolean)
   (vocab-size     : :fixnum)
   (eos-id         : :fixnum)
   (tpb            : :fixnum)
   (max-seq        : :fixnum)
   (max-batch      : :fixnum)
   (is-ssm?        : :boolean)
   (branch-k       : :fixnum)
   (det-gemm       : :fixnum)
   (min-prob       : :flonum)   ;; per-step top-1 prob threshold (0.0 disables)
   (adaptive?      : :boolean)  ;; cost-aware EWMA adaptive cooldown/probe
   (dag-installed? : :boolean)  ;; private 'decode fast DAG installed on engine
   reqs)
  final: #t)

(def *ed-lease-slot*     (create-spec-lease-slot 'kont-external-draft-slot))
(def *ed-waves*          (make-atomic-fxbox 0))
(def *ed-draft-steps*    (make-atomic-fxbox 0))
(def *ed-sync-toks*      (make-atomic-fxbox 0))
(def *ed-lcp-reused*     (make-atomic-fxbox 0))
(def *ed-rollbacks*      (make-atomic-fxbox 0))
(def *ed-early-stops*    (make-atomic-fxbox 0))
(def *ed-cooldown-skips* (make-atomic-fxbox 0))
(def *ed-probe-waves*    (make-atomic-fxbox 0))
(def *ed-faults*         (make-atomic-fxbox 0))
(def *ed-draft-us*       (make-atomic-fxbox 0))
(def *ed-pressure-skips* (make-atomic-fxbox 0))

(def +ed-cooldown-max+ 4)
(def +ed-probe-w+      2)

;; Read once at attach time (strictly zero `getenv` inside hot decode loops).
(def (%ed-env-min-prob) => :flonum
  (let ((raw (getenv "KONTINUUM_DRAFT_MIN_PROB" #f)))
    (if (and (string? raw) (fx> (string-length raw) 0))
      (let ((n (string->number raw)))
        (if (and (real? n) (finite? n) (>= n 0.0))
          (let ((f (exact->inexact n)))
            (if (and (flonum? f) (finite? f))
              (if (> f 0.99) 0.99 (:- f :flonum))
              0.35))
          0.35))
      0.35)))

(def (%ed-env-adaptive?) => :boolean
  (let ((raw (getenv "KONTINUUM_DRAFT_ADAPTIVE" #f)))
    (not (and (string? raw)
              (or (string=? raw "0")
                  (string=? raw "false")
                  (string=? raw "off")
                  (string=? raw "no"))))))

;; Delegate adaptive window/cooldown & compatibility directly to DecodeEngine.
(def (adaptive-draft-step (max-w : :fixnum) (probe-w : :fixnum) (cooldown-max : :fixnum)
                          (cooldown : :fixnum) (acc-bp : :fixnum) (cost-bp : :fixnum)
                          (just-exited? : :boolean))
  (spec-draft-adaptive-window-step max-w probe-w cooldown-max cooldown acc-bp cost-bp just-exited?))

(def (external-draft-compatible? (target-vocab : :fixnum) (draft-vocab : :fixnum)
                                 (target-eos : :fixnum) (draft-eos : :fixnum))
  => :boolean
  (spec-draft-compatible? target-vocab draft-vocab target-eos draft-eos))

(def (external-draft-active?) => :boolean
  (spec-lease-slot-active? *ed-lease-slot*))

;; Single-owner `:std/actor` serializer for an `ext-draft-ctx` (zero mutexes, zero polling).
(def proto:/kontinuum-external-draft-owner "/tao3k/kontinuum/external-draft-owner/v1")

(def (%ed-start-owner-actor!)
  (let* ((ready (make-completion 'ed-owner-ready))
         (th
          (spawn-actor
            (lambda ()
              (actor-local-state)
              (completion-try-post! ready #t)
              (let lp ()
                (<- protocol: proto:/kontinuum-external-draft-owner
                    (['exec thunk reply]
                     (with-catch
                       (lambda (e)
                         (completion-try-post! (:- reply Completion) (cons 'err e)))
                       (lambda ()
                         (call-with-values thunk
                           (lambda vals
                             (completion-try-post! (:- reply Completion) (cons 'ok vals))))))
                     (lp))
                    ('stop
                     (--> 'stopped)))))
            '()
            'kont-external-draft-owner
            #f)))
    (completion-wait! ready)
    (LocalActor th)))

(def (%ed-call-owner! (e : ext-draft-ctx) (thunk : :procedure))
  (let* ((peer  (:- e.owner-th Peer))
         (reply (make-completion 'ed-owner-reply))
         (env   (Envelope source:   (actor-local-peer)
                          dest:     peer
                          message:  ['exec thunk reply]
                          protocol: proto:/kontinuum-external-draft-owner
                          continue: #f
                          options:  #f)))
    (if (LocalActor? peer)
      (using (d peer :- LocalActor)
        (thread-send-fast! d.thread env))
      (send-message! env))
    (let ((res (completion-wait! reply)))
      (if (and (pair? res) (eq? (car res) 'ok))
        (apply values (cdr res))
        (raise (if (pair? res) (cdr res) (error "external-draft owner actor fault")))))))

(def (%ed-stop-owner-actor! peer) => :void
  (when (Peer? peer)
    (with-catch void
      (lambda () (actor-call (:- peer Peer) 'stop proto:/kontinuum-external-draft-owner timeout: 5.0))))
  (void))

(def (%ed-destroy-ctx! ec) => :void
  (when (ext-draft-ctx? ec)
    (using (e ec :- ext-draft-ctx)
      ;; Exact-once atomic rendezvous with attach's provider registration (`0/-1/pgen`).
      (let ((pgen (atomic-fxbox-swap! e.prov-gen-box -1 (memory-order acquire-release))))
        (when (fx> pgen 0)
          (unregister-external-draft-provider-if-gen! pgen)))
      (%ed-stop-owner-actor! e.owner-th)
      (hash-for-each
        (lambda (_k dr)
          (using (d dr :- ext-draft-req)
            (when d.seq
              (emmu-seq-release-all! d.seq)
              (set! d.seq #f))))
        e.reqs)
      (when e.bctx (c-kont-batch-ctx-destroy e.bctx))
      (when e.engine (c-kont-engine-destroy e.engine))
      (when e.arena (emmu-arena-destroy! e.arena))
      (when (and e.owns-model? e.model) (c-kont-model-destroy e.model))))
  (void))

(def (reset-external-draft-metrics!) => :void
  (atomic-fxbox-set! *ed-waves* 0 (memory-order release))
  (atomic-fxbox-set! *ed-draft-steps* 0 (memory-order release))
  (atomic-fxbox-set! *ed-sync-toks* 0 (memory-order release))
  (atomic-fxbox-set! *ed-lcp-reused* 0 (memory-order release))
  (atomic-fxbox-set! *ed-rollbacks* 0 (memory-order release))
  (atomic-fxbox-set! *ed-early-stops* 0 (memory-order release))
  (atomic-fxbox-set! *ed-cooldown-skips* 0 (memory-order release))
  (atomic-fxbox-set! *ed-probe-waves* 0 (memory-order release))
  (atomic-fxbox-set! *ed-faults* 0 (memory-order release))
  (atomic-fxbox-set! *ed-draft-us* 0 (memory-order release))
  (atomic-fxbox-set! *ed-pressure-skips* 0 (memory-order release))
  (void))

(def (%ed-ensure-cap! (dr : ext-draft-req) (need : :fixnum)) => :void
  (using (d dr :- ext-draft-req)
    (let ((cap (vector-length d.cached)))
      (when (fx> need cap)
        (let* ((nc (fxmax need (fx* (fxmax 32 cap) 2)))
               (nv (make-vector nc 0)))
          (let lp ((i 0))
            (when (fx< i d.len)
              (vector-set! nv i (vector-ref d.cached i))
              (lp (fx+ i 1))))
          (set! d.cached nv)))))
  (void))

(def (%ed-lcp-s32-vec hbuf (target-len : :fixnum) (cvec : :vector) (clen : :fixnum)) => :fixnum
  (let ((lim (fxmin target-len clen)))
    (let lp ((i 0))
      (if (and (fx< i lim) (fx= (s32vector-ref hbuf i) (vector-ref cvec i)))
        (lp (fx+ i 1))
        i))))

;; Chunked batched forward execution feeding `hbuf[start .. end-1]` at positions `[start .. end-1]`.
(def (%ed-feed-range! (ec : ext-draft-ctx) seq hbuf (start : :fixnum) (end : :fixnum)) => :boolean
  (using (e ec :- ext-draft-ctx)
    (let ((lim (fxmax 1 e.max-batch)))
      (let clp ((p start))
        (if (fx>= p end)
          #t
          (let ((cnt (fxmin lim (fx- end p))))
            (c-kont-batch-reset e.bctx)
            (let plp ((i 0) (ok? #t))
              (if (or (not ok?) (fx>= i cnt))
                (if (and ok? (fx= (c-kont-engine-batch-exec e.engine e.bctx e.det-gemm 0) cnt))
                  (clp (fx+ p cnt))
                  #f)
                (plp (fx+ i 1)
                     (fx>= (c-kont-batch-push-unmasked
                             e.bctx seq (fx+ p i) (s32vector-ref hbuf (fx+ p i)))
                           0))))))))))

;; Exact incremental LCP prefix sync (Lean Thm 2). Leaves `dr.seq` matching `hbuf[0..cur-pos)`.
(def (%ed-sync-req! (ec : ext-draft-ctx) (dr : ext-draft-req) hbuf (cur-pos : :fixnum)) => :boolean
  (using ((e ec :- ext-draft-ctx)
          (d dr :- ext-draft-req))
    (let* ((lcp (%ed-lcp-s32-vec hbuf cur-pos d.cached d.len))
           (need-reset? (and e.is-ssm? (fx< lcp d.len))))
      (when (fx> lcp 0)
        (atomic-fxbox-fetch-add! *ed-lcp-reused* lcp (memory-order relaxed)))
      (let ((rb-ok? #t))
        (when (fx< lcp d.len)
          (atomic-fxbox-fetch-add! *ed-rollbacks* 1 (memory-order relaxed))
          (if need-reset?
            (begin
              (when d.seq (emmu-seq-release-all! d.seq))
              (set! d.seq (emmu-seq-create e.arena (fxmax 1 (fxquotient (fx+ e.max-seq e.tpb -1) e.tpb))))
              (set! d.len 0)
              (set! lcp 0))
            (let* ((old-blks (fxquotient (fx+ d.len e.tpb -1) e.tpb))
                   (keep-blks (fxquotient (fx+ lcp e.tpb -1) e.tpb)))
              (if (and d.seq (fx> old-blks keep-blks))
                (if (fx= keep-blks 0)
                  (begin
                    (emmu-seq-release-all! d.seq)
                    (set! d.seq (emmu-seq-create e.arena (fxmax 1 (fxquotient (fx+ e.max-seq e.tpb -1) e.tpb))))
                    (set! d.len 0))
                  (let ((nf (emmu-seq-fork-prefix d.seq keep-blks)))
                    (if nf
                      (begin
                        (emmu-seq-release-all! d.seq)
                        (set! d.seq nf)
                        (set! d.len lcp))
                      ;; Fail closed: never claim truncated `d.len` over un-truncated physical blocks.
                      (set! rb-ok? #f))))
                (set! d.len lcp)))))
        (if (or (not rb-ok?) (not d.seq))
          #f
          (let ((delta (fx- cur-pos lcp)))
            (if (fx<= delta 0)
              #t
              (if (%ed-feed-range! ec d.seq hbuf lcp cur-pos)
                (begin
                  (%ed-ensure-cap! dr cur-pos)
                  (let wlp ((i lcp))
                    (when (fx< i cur-pos)
                      (vector-set! d.cached i (s32vector-ref hbuf i))
                      (wlp (fx+ i 1))))
                  (set! d.len cur-pos)
                  (atomic-fxbox-fetch-add! *ed-sync-toks* delta (memory-order relaxed))
                  #t)
                #f))))))))

;; Propose `K=1` linear greedy chain directly into `f` (zero fork on attention drafts!).
;; When `e.min-prob > 0.0`, reads exact top-1 softmax probability (`want_l=3` is free on Metal)
;; and early-stops at the first step where `p1 < e.min-prob` (Lean Thm 2 `confStopLen`).
;; Returns `(values n-branches added steps-executed first-stopped-p1-bp)`.
(def (%ed-propose-linear! (ec : ext-draft-ctx) (dr : ext-draft-req)
                          (cur-pos : :fixnum) (root-tok : :fixnum)
                          (w-req : :fixnum) (eos : :fixnum) (f : spec-tree-frontier))
  (using ((e ec :- ext-draft-ctx)
          (d dr :- ext-draft-req))
    (let ((work-seq (if e.is-ssm? (emmu-seq-fork d.seq) d.seq))
          (own-fork? e.is-ssm?)
          (gate? (> e.min-prob 0.0))
          (conf-f32 (if (> e.min-prob 0.0) (make-f32vector 4 0.0) #f))
          (added 0)
          (steps-run 0)
          (stop0-bp -1))
      (if (not work-seq)
        (values 0 0 0 -1)
        (dynamic-wind
          void
          (lambda ()
            (let lp ((step 0) (tok root-tok) (par 0))
              (let ((pos (fx+ cur-pos step)))
                (when (and (fx< step w-req) (fx< pos e.max-seq))
                  (c-kont-batch-reset e.bctx)
                  (when (and (fx>= (c-kont-batch-push-unmasked e.bctx work-seq pos tok) 0)
                             (fx= (c-kont-engine-batch-exec e.engine e.bctx e.det-gemm (if gate? 3 1)) 1))
                    (set! steps-run (fx+ steps-run 1))
                    (atomic-fxbox-fetch-add! *ed-draft-steps* 1 (memory-order relaxed))
                    (unless own-fork?
                      (%ed-ensure-cap! dr (fx+ pos 1))
                      (vector-set! d.cached pos tok)
                      (set! d.len (fx+ pos 1)))
                    (let* ((nt (c-kont-batch-result-token e.bctx 0))
                           (p1 (if (and gate?
                                        (fx= (engine-row-confidence-f32-for-eng! e.engine 0 conf-f32) 1))
                                 (f32vector-ref conf-f32 1)
                                 1.0)))
                      (if (and gate? (< p1 e.min-prob))
                        (begin
                          (atomic-fxbox-fetch-add! *ed-early-stops* 1 (memory-order relaxed))
                          (when (fx= step 0)
                            (set! stop0-bp
                              (fxmin 10000 (fxmax 0 (inexact->exact (round (* p1 10000.0))))))))
                        (when (and (fx>= nt 0) (or (fx< eos 0) (not (fx= nt eos))))
                          (let ((nid (spec-tree-atomic-append! f par nt)))
                            (when (fx> nid 0)
                              (set! added (fx+ added 1))
                              (lp (fx+ step 1) nt nid))))))))))
            (values (if (fx> added 0) 1 0) added steps-run stop0-bp))
          (lambda ()
            (when own-fork? (emmu-seq-release-all! work-seq))))))))

;; Propose coalesced top-K branching tree (`K=2..4`, depth `w-req`) via O(1) COW forks.
(def (%ed-propose-topk-tree! (ec : ext-draft-ctx) (dr : ext-draft-req)
                             (cur-pos : :fixnum) (root-tok : :fixnum)
                             (w-req : :fixnum) (k-req : :fixnum)
                             (eos : :fixnum) (f : spec-tree-frontier))
  (using ((e ec :- ext-draft-ctx)
          (d dr :- ext-draft-req))
    (let ((root-fork #f)
          (bforks (make-vector k-req #f))
          (bnodes (make-s32vector k-req -1))
          (btoks  (make-s32vector k-req -1))
          (nb 0)
          (added 0))
      (dynamic-wind
        void
        (lambda ()
          (set! root-fork (emmu-seq-fork d.seq))
          (when (and root-fork (fx< cur-pos e.max-seq))
            (c-kont-batch-reset e.bctx)
            (when (and (fx>= (c-kont-batch-push-unmasked e.bctx root-fork cur-pos root-tok) 0)
                       (fx= (c-kont-engine-batch-exec e.engine e.bctx e.det-gemm 3) 1))
              (atomic-fxbox-fetch-add! *ed-draft-steps* 1 (memory-order relaxed))
              (let* ((top-ids (make-s32vector k-req -1))
                     (top-pr  (make-f32vector k-req 0.0))
                     (got (engine-row-topk-s32-for-eng! e.engine 0 k-req top-ids top-pr)))
                (let ilp ((i 0))
                  (when (fx< i got)
                    (let ((tid (s32vector-ref top-ids i)))
                      (when (and (fx>= tid 0) (or (fx< eos 0) (not (fx= tid eos))))
                        (let ((nid (spec-tree-atomic-append! f 0 tid)))
                          (when (fx> nid 0)
                            (s32vector-set! bnodes nb nid)
                            (s32vector-set! btoks nb tid)
                            (set! nb (fx+ nb 1))
                            (set! added (fx+ added 1))))))
                    (ilp (fx+ i 1))))
                (when (and (fx> nb 0) (fx> w-req 1))
                  (let ((fk-ok? #t))
                    (let flp ((b 0))
                      (when (and fk-ok? (fx< b nb))
                        (let ((bf (emmu-seq-fork root-fork)))
                          (if bf (vector-set! bforks b bf) (set! fk-ok? #f)))
                        (flp (fx+ b 1))))
                    (when fk-ok?
                      (let ((alive (make-vector nb #t))
                            (slot->b (make-s32vector nb 0)))
                        (let dlp ((dep 1))
                          (when (and (fx< dep w-req) (fx< (fx+ cur-pos dep) e.max-seq))
                            (c-kont-batch-reset e.bctx)
                            (let ((np 0) (pok? #t))
                              (let plp ((b 0))
                                (when (and pok? (fx< b nb))
                                  (when (vector-ref alive b)
                                    (if (fx>= (c-kont-batch-push-unmasked
                                                e.bctx (vector-ref bforks b)
                                                (fx+ cur-pos dep) (s32vector-ref btoks b))
                                              0)
                                      (begin (s32vector-set! slot->b np b) (set! np (fx+ np 1)))
                                      (set! pok? #f)))
                                  (plp (fx+ b 1))))
                              (when (and pok? (fx> np 0)
                                         (fx= (c-kont-engine-batch-exec e.engine e.bctx e.det-gemm 1) np))
                                (atomic-fxbox-fetch-add! *ed-draft-steps* 1 (memory-order relaxed))
                                (let rlp ((sl 0))
                                  (when (fx< sl np)
                                    (let* ((b (s32vector-ref slot->b sl))
                                           (nt (c-kont-batch-result-token e.bctx sl)))
                                      (if (or (fx< nt 0) (and (fx>= eos 0) (fx= nt eos)))
                                        (vector-set! alive b #f)
                                        (let ((nid (spec-tree-atomic-append! f (s32vector-ref bnodes b) nt)))
                                          (if (fx> nid 0)
                                            (begin
                                              (s32vector-set! bnodes b nid)
                                              (s32vector-set! btoks b nt)
                                              (set! added (fx+ added 1)))
                                            (vector-set! alive b #f)))))
                                    (rlp (fx+ sl 1))))
                                (dlp (fx+ dep 1)))))))))))))
          (values (if (fx> added 0) nb 0) added))
        (lambda ()
          (let clp ((b 0))
            (when (fx< b k-req)
              (let ((bf (vector-ref bforks b)))
                (when bf
                  (vector-set! bforks b #f)
                  (emmu-seq-release-all! bf)))
              (clp (fx+ b 1))))
          (when root-fork
            (emmu-seq-release-all! root-fork)
            (set! root-fork #f)))))))

(def (%ed-propose-frontier! st req (cur-pos : :fixnum) (max-w : :fixnum)
                            (max-b : :fixnum) (f : spec-tree-frontier))
  ;; RT-169: Live residency firewall BEFORE locking `e.mu`, creating draft seqs,
  ;; or launching secondary-GPU `c-kont-engine-batch-exec`.
  (let-values (((ag? ma? lvl) (vm-residency-live-state)))
    (let-values (((gov-w gov-k ed-ok?) (vm-residency-external-draft-plan max-w max-b ag? ma? lvl)))
      (cond
       ((or (fx<= max-w 0) (not (external-draft-active?)))
        (values 0 0))
       ((not ed-ok?)
        (atomic-fxbox-fetch-add! *ed-pressure-skips* 1 (memory-order relaxed))
        (vm-residency-governor-record-ext-draft-skip!)
        (values 0 0))
       (else
        (let ((t0 (now-s)))
          (spec-lease-slot-with-borrow
            *ed-lease-slot*
            (lambda (ec)
              (using ((e ec :- ext-draft-ctx)
                      (s st :- server-state)
                      (r req :- gen-req))
                (%ed-call-owner! e
                  (lambda ()
                    (if (fx>= cur-pos e.max-seq)
                      (values 0 0)
                      (let-values (((hbuf hlen) (get-req-history-s32! req)))
                        (if (fx< hlen cur-pos)
                          (begin
                            (atomic-fxbox-fetch-add! *ed-faults* 1 (memory-order relaxed))
                            (values 0 0))
                          (let* ((rid r.id)
                                 (dr0 (hash-get e.reqs rid))
                                 (dr  (or dr0
                                          (let* ((mb (fxmax 1 (fxquotient (fx+ e.max-seq e.tpb -1) e.tpb)))
                                                 (sq (emmu-seq-create e.arena mb)))
                                            (and sq
                                                 (let ((nd (make-ext-draft-req
                                                             sq
                                                             (make-vector (fxmax 64 (fx+ cur-pos 16)) 0)
                                                             0
                                                             5000 0 #f 5.0 30.0 0)))
                                                   (hash-put! e.reqs rid nd)
                                                   nd))))))
                            (if (not dr)
                              (begin
                                (atomic-fxbox-fetch-add! *ed-faults* 1 (memory-order relaxed))
                                (values 0 0))
                              (using (d dr :- ext-draft-req)
                                (let* ((w-cap (fxmin gov-w (fxmax 0 (fx- e.max-seq cur-pos))))
                                       (cost-bp (spec-draft-compute-cost-bp d.draft-step-ms d.target-wave-ms))
                                       (was-probe? (and e.adaptive? (fx= d.cooldown 0) d.just-exited-cd?))
                                       (prev-cd d.cooldown))
                                  (let-values (((w-eff next-cd)
                                                (if e.adaptive?
                                                  (adaptive-draft-step
                                                    w-cap +ed-probe-w+ +ed-cooldown-max+
                                                    d.cooldown d.ewma-acc-bp cost-bp d.just-exited-cd?)
                                                  (values w-cap 0))))
                                    (set! d.cooldown next-cd)
                                    (set! d.just-exited-cd?
                                      (and e.adaptive? (fx= prev-cd 1) (fx= next-cd 0)))
                                    (if (fx<= w-eff 0)
                                      (begin
                                        (set! d.last-drafted 0)
                                        (atomic-fxbox-fetch-add! *ed-cooldown-skips* 1 (memory-order relaxed))
                                        (values 0 0))
                                      (begin
                                        (when was-probe?
                                          (atomic-fxbox-fetch-add! *ed-probe-waves* 1 (memory-order relaxed)))
                                        (if (not (%ed-sync-req! ec (:- dr ext-draft-req) hbuf cur-pos))
                                          (begin
                                            (atomic-fxbox-fetch-add! *ed-faults* 1 (memory-order relaxed))
                                            (values 0 0))
                                          (let* ((eos (c-kont-tok-eos-id s.tok))
                                                 (k-eff (fxmax 1 (fxmin e.branch-k (fxmin 4 gov-k))))
                                                 (td0 (now-s)))
                                            (let-values (((nb added steps-run stop0-bp)
                                                          (if (fx= k-eff 1)
                                                            (%ed-propose-linear! ec (:- dr ext-draft-req) cur-pos r.last-tok w-eff eos f)
                                                            (let-values (((nb2 a2)
                                                                          (%ed-propose-topk-tree! ec (:- dr ext-draft-req) cur-pos r.last-tok w-eff k-eff eos f)))
                                                              (values nb2 a2 (if (fx> a2 0) w-eff 1) -1)))))
                                              (let ((step-elapsed-ms (* (- (now-s) td0) 1000.0)))
                                                (when (and (fx> steps-run 0) (finite? step-elapsed-ms) (> step-elapsed-ms 0.0))
                                                  (let ((per-step (/ step-elapsed-ms (:- (exact->inexact steps-run) :flonum))))
                                                    (set! d.draft-step-ms
                                                      (spec-draft-update-ewma-ms d.draft-step-ms per-step 0.3)))))
                                              (when (fx>= stop0-bp 0)
                                                (set! d.ewma-acc-bp
                                                  (fxquotient (fx+ (fx* 6 d.ewma-acc-bp) (fx* 4 stop0-bp)) 10)))
                                              (set! d.last-drafted added)
                                              (when (fx> added 0)
                                                (atomic-fxbox-fetch-add! *ed-waves* 1 (memory-order relaxed)))
                                              (let ((us-raw (* (- (now-s) t0) 1000000.0)))
                                                (when (and (finite? us-raw) (>= us-raw 0.0))
                                                  (atomic-fxbox-fetch-add! *ed-draft-us*
                                                    (inexact->exact (round us-raw))
                                                    (memory-order relaxed))))
                                              (values nb added))))))))))))))))))
            (lambda () (values 0 0)))))))))

;; Attach an already-constructed `kont_model_t*` as the live `ExternalTinyDraft` provider.
;; Fail-closed rejects vocab/EOS mismatch without mutating global state.
(def (attach-external-draft-handle! draft-model (label : :string)
                                    (backend : :string)
                                    (target-vocab : :fixnum)
                                    (target-eos : :fixnum := -1)
                                    (draft-eos : :fixnum := -1)
                                    (arena-blocks : :fixnum := 256)
                                    (max-seq : :fixnum := 4096)
                                    (max-batch : :fixnum := 64)
                                    (branch-k : :fixnum := 1)
                                    (det-gemm : :fixnum := 1)
                                    (owns-model? : :boolean := #f))
  => :boolean
  (let ((dv (if draft-model (c-kont-model-vocab-size draft-model) 0))
        ;; RT-169: Fail-closed reject attaching secondary draft arena/engine under high pressure/OPEN.
        (attach-ok? (:- (let-values (((ag? ma? lvl) (vm-residency-live-state)))
                          (vm-residency-external-draft-attach-admissible? ag? ma? lvl))
                        :boolean)))
    (if (not attach-ok?)
      (begin
        (atomic-fxbox-fetch-add! *ed-pressure-skips* 1 (memory-order relaxed))
        (vm-residency-governor-record-ext-draft-skip!)
        #f)
      (if (not (external-draft-compatible? target-vocab dv target-eos draft-eos))
        #f
      (let* ((tpb (fxmax 1 (c-kont-model-tokens-per-block draft-model)))
             (is-ssm? (fx= (c-kont-model-state-kind draft-model) 2))
             (arena (emmu-arena-create (fxmax 16 arena-blocks) (c-kont-model-kv-block-bytes draft-model)))
             (mb (fxmax 8 max-batch))
             (ms (fxmax 16 max-seq))
             (eng (and arena (c-kont-engine-create backend draft-model arena mb ms)))
             (bc  (and eng (c-kont-batch-ctx-create draft-model mb ms))))
        (if (not (and arena eng bc))
          (begin
            (when bc (c-kont-batch-ctx-destroy bc))
            (when eng (c-kont-engine-destroy eng))
            (when arena (emmu-arena-destroy! arena))
            #f)
          (let* ((eff-det (if (fx= det-gemm 0) 0 1))
                 (dag-ok? (install-private-engine-dag! eng draft-model (fx= eff-det 1) 'decode 16))
                 (ctx (make-ext-draft-ctx
                        (%ed-start-owner-actor!)
                        (make-atomic-fxbox 0)
                        label draft-model arena eng bc owns-model?
                        dv draft-eos tpb ms mb is-ssm?
                        (fxmax 1 (fxmin 4 branch-k))
                        eff-det
                        (%ed-env-min-prob)
                        (%ed-env-adaptive?)
                        dag-ok?
                        (make-hash-table))))
            (let ((slot-gen (spec-lease-slot-swap! *ed-lease-slot* ctx %ed-destroy-ctx!)))
              (if (fx> slot-gen 0)
                (begin
                  (when (fx= (atomic-fxbox-ref (ext-draft-ctx-prov-gen-box ctx) (memory-order acquire)) 0)
                    (let* ((pgen (register-external-draft-provider-with-gen!
                                   (make-draft-provider 'external-tiny-draft 'external %ed-propose-frontier!)))
                           (prev (atomic-fxbox-compare-and-swap!
                                   (ext-draft-ctx-prov-gen-box ctx) 0 pgen (memory-order acquire-release))))
                      (unless (fx= prev 0)
                        (unregister-external-draft-provider-if-gen! pgen))))
                  #t)
                (begin
                  (%ed-destroy-ctx! ctx)
                  #f))))))))))

;; Load a draft model from disk and attach fail-closed against `target-model` / `target-tok`.
(def (attach-external-draft-model! (model-dir : :string) (format-req : :string)
                                   (dtype-req : :string) (backend : :string)
                                   (tpb : :fixnum)
                                   (target-vocab : :fixnum) (target-eos : :fixnum)
                                   (arena-blocks : :fixnum := 256)
                                   (max-seq : :fixnum := 4096)
                                   (max-batch : :fixnum := 64)
                                   (branch-k : :fixnum := 1)
                                   (det-gemm : :fixnum := 1))
  => :boolean
  (let ((dm (c-kont-model-load model-dir format-req dtype-req tpb)))
    (if (not dm)
      #f
      (let* ((_ (when (fx= det-gemm 0)
                  (let ((q8-id (dtype-parse "q8_0")))
                    (when (fx>= q8-id 0)
                      (c-kont-model-set-kv-dtype dm q8-id)))))
             (tok-path (if (fx= (probe-model-format-kind model-dir) 2)
                         model-dir
                         (string-append model-dir "/tokenizer.json")))
             (dtok (if (file-exists? tok-path) (c-kont-tok-load tok-path) #f))
             (deos (if dtok (c-kont-tok-eos-id dtok) -1))
             (_ (when dtok (c-kont-tok-destroy dtok)))
             (ok? (attach-external-draft-handle!
                    dm model-dir backend target-vocab target-eos deos
                    arena-blocks max-seq max-batch branch-k det-gemm #t)))
        (unless ok?
          (c-kont-model-destroy dm))
        ok?))))

;; Record target verification acceptance & latency feedback for per-request adaptive control.
(def (record-external-draft-feedback! (req-id : :string) (drafted : :fixnum)
                                      (accepted : :fixnum) (verify-ms : :flonum))
  => :void
  (spec-lease-slot-with-borrow
    *ed-lease-slot*
    (lambda (ec)
      (using (e ec :- ext-draft-ctx)
        (%ed-call-owner! e
          (lambda ()
            (let ((dr (hash-get e.reqs req-id)))
              (when dr
                (using (d dr :- ext-draft-req)
                  (set! d.target-wave-ms
                    (spec-draft-update-ewma-ms d.target-wave-ms verify-ms 0.3))
                  (when (fx> drafted 0)
                    (let ((obs-bp (fxmin 10000 (fxmax 0 (fxquotient (fx* accepted 10000) drafted)))))
                      (set! d.ewma-acc-bp
                        (fxquotient (fx+ (fx* 6 d.ewma-acc-bp) (fx* 4 obs-bp)) 10)))))))))))
    void)
  (void))

(def (release-external-draft-req! (req-id : :string)) => :void
  (spec-lease-slot-with-borrow
    *ed-lease-slot*
    (lambda (ec)
      (using (e ec :- ext-draft-ctx)
        (%ed-call-owner! e
          (lambda ()
            (let ((dr (hash-get e.reqs req-id)))
              (when dr
                (hash-remove! e.reqs req-id)
                (using (d dr :- ext-draft-req)
                  (when d.seq
                    (emmu-seq-release-all! d.seq)
                    (set! d.seq #f)))))))))
    void)
  (void))

(def (shutdown-external-draft!) => :void
  (spec-lease-slot-clear! *ed-lease-slot*)
  (void))

(def (external-draft-telemetry)
  (let ((h (spec-lease-slot-with-borrow
             *ed-lease-slot*
             (lambda (ec)
               (using (e ec :- ext-draft-ctx)
                 (%ed-call-owner! e
                   (lambda ()
                     (hash ("attached"         #t)
                           ("model"            e.label)
                           ("vocab_size"       e.vocab-size)
                           ("branch_k"         e.branch-k)
                           ("is_ssm"           e.is-ssm?)
                           ("min_prob"         e.min-prob)
                           ("adaptive"         e.adaptive?)
                           ("dag_installed"    e.dag-installed?)
                           ("live_draft_seqs"  (hash-length e.reqs))
                           ("live_draft_slabs" (emmu-arena-live-blocks e.arena)))))))
             (lambda ()
               (hash ("attached"         #f)
                     ("model"            #f)
                     ("vocab_size"       0)
                     ("branch_k"         0)
                     ("is_ssm"           #f)
                     ("min_prob"         0.0)
                     ("adaptive"         #f)
                     ("dag_installed"    #f)
                     ("live_draft_seqs"  0)
                     ("live_draft_slabs" 0))))))
    (hash-put! h "hot_path_wired" #t)
    (hash-put! h "waves" (atomic-fxbox-ref *ed-waves* (memory-order acquire)))
    (hash-put! h "draft_steps" (atomic-fxbox-ref *ed-draft-steps* (memory-order acquire)))
    (hash-put! h "sync_tokens" (atomic-fxbox-ref *ed-sync-toks* (memory-order acquire)))
    (hash-put! h "lcp_reused_tokens" (atomic-fxbox-ref *ed-lcp-reused* (memory-order acquire)))
    (hash-put! h "rollbacks" (atomic-fxbox-ref *ed-rollbacks* (memory-order acquire)))
    (hash-put! h "early_stops" (atomic-fxbox-ref *ed-early-stops* (memory-order acquire)))
    (hash-put! h "cooldown_skips" (atomic-fxbox-ref *ed-cooldown-skips* (memory-order acquire)))
    (hash-put! h "probe_waves" (atomic-fxbox-ref *ed-probe-waves* (memory-order acquire)))
    (hash-put! h "faults" (atomic-fxbox-ref *ed-faults* (memory-order acquire)))
    (hash-put! h "pressure_skips" (atomic-fxbox-ref *ed-pressure-skips* (memory-order acquire)))
    (hash-put! h "draft_ms_total"
      (/ (exact->inexact (atomic-fxbox-ref *ed-draft-us* (memory-order acquire))) 1000.0))
    h))
