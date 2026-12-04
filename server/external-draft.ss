;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Stage XXI-3 (ADR-0071 Pillar II Completion): Stateful `ExternalTinyDraft`
;;; Speculative Model Provider (`server/external-draft.ss`).
;;;
;;; Plugs directly into `server/draft-provider.ss` Tier 2 via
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
;;;     from `finish-req!` in `server/rollback-engine.ss` + `shutdown-external-draft!`).
;;;
;;; Typed AOT hot-path module (consumes POO-lowered snapshots): ZERO `Any`/`:t`, ZERO `(thread-sleep!`.

(import :std/sync/atomic
        :tao3k/kontinuum/csrc/ffi-arena
        :tao3k/kontinuum/csrc/ffi-model-props
        :tao3k/kontinuum/csrc/ffi-engine
        :tao3k/kontinuum/csrc/ffi-looped
        :tao3k/kontinuum/server/http-json
        :tao3k/kontinuum/server/serve-types
        :tao3k/kontinuum/server/lineage-pool
        :tao3k/kontinuum/server/spec-tree-actors
        :tao3k/kontinuum/server/draft-provider)

(export external-draft-compatible?
        external-draft-active?
        attach-external-draft-model!
        attach-external-draft-handle!
        release-external-draft-req!
        shutdown-external-draft!
        external-draft-telemetry
        reset-external-draft-metrics!)

(defstruct ext-draft-req
  (seq                ;; kont_seq_t*
   (cached : :vector) ;; cached token IDs written into `seq` at [0..len)
   (len    : :fixnum))
  final: #t)

(defstruct ext-draft-ctx
  ((label     : :string)
   model              ;; kont_model_t*
   arena              ;; kont_arena_t*
   engine             ;; kont_engine_t*
   bctx               ;; kont_batch_ctx_t*
   (owns-model? : :boolean)
   (vocab-size  : :fixnum)
   (eos-id      : :fixnum)
   (tpb         : :fixnum)
   (max-seq     : :fixnum)
   (max-batch   : :fixnum)
   (is-ssm?     : :boolean)
   (branch-k    : :fixnum)
   (det-gemm    : :fixnum)
   reqs)
  final: #t)

(def *ed-mu*          (make-mutex 'kont-external-draft))
(def *ed-ctx*         #f)
(def *ed-active-flag* (make-atomic-fxbox 0))
(def *ed-waves*       (make-atomic-fxbox 0))
(def *ed-draft-steps* (make-atomic-fxbox 0))
(def *ed-sync-toks*   (make-atomic-fxbox 0))
(def *ed-lcp-reused*  (make-atomic-fxbox 0))
(def *ed-rollbacks*   (make-atomic-fxbox 0))
(def *ed-faults*      (make-atomic-fxbox 0))
(def *ed-draft-us*    (make-atomic-fxbox 0))

;; Lean Thm 1 fail-closed compatibility predicate.
(def (external-draft-compatible? (target-vocab : :fixnum) (draft-vocab : :fixnum)
                                 (target-eos : :fixnum) (draft-eos : :fixnum))
  => :boolean
  (and (fx> target-vocab 0)
       (fx= draft-vocab target-vocab)
       (or (fx< target-eos 0)
           (fx< draft-eos 0)
           (fx= draft-eos target-eos))))

(def (external-draft-active?) => :boolean
  (not (fx= (atomic-fxbox-ref *ed-active-flag* (memory-order acquire)) 0)))

(def (reset-external-draft-metrics!) => :void
  (atomic-fxbox-set! *ed-waves* 0 (memory-order release))
  (atomic-fxbox-set! *ed-draft-steps* 0 (memory-order release))
  (atomic-fxbox-set! *ed-sync-toks* 0 (memory-order release))
  (atomic-fxbox-set! *ed-lcp-reused* 0 (memory-order release))
  (atomic-fxbox-set! *ed-rollbacks* 0 (memory-order release))
  (atomic-fxbox-set! *ed-faults* 0 (memory-order release))
  (atomic-fxbox-set! *ed-draft-us* 0 (memory-order release))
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
      (when (fx< lcp d.len)
        (atomic-fxbox-fetch-add! *ed-rollbacks* 1 (memory-order relaxed))
        (if need-reset?
          (begin
            (when d.seq (c-kont-seq-release-all d.seq))
            (set! d.seq (c-kont-seq-create e.arena (fxmax 1 (fxquotient (fx+ e.max-seq e.tpb -1) e.tpb))))
            (set! d.len 0)
            (set! lcp 0))
          (let* ((old-blks (fxquotient (fx+ d.len e.tpb -1) e.tpb))
                 (keep-blks (fxquotient (fx+ lcp e.tpb -1) e.tpb)))
            (when (and d.seq (fx> old-blks keep-blks))
              (if (fx= keep-blks 0)
                (begin
                  (c-kont-seq-release-all d.seq)
                  (set! d.seq (c-kont-seq-create e.arena (fxmax 1 (fxquotient (fx+ e.max-seq e.tpb -1) e.tpb)))))
                (let ((nf (c-kont-seq-fork-prefix d.seq keep-blks)))
                  (when nf
                    (c-kont-seq-release-all d.seq)
                    (set! d.seq nf)))))
            (set! d.len lcp))))
      (if (not d.seq)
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
              #f)))))))

;; Propose `K=1` linear greedy chain directly into `f` (zero fork on attention drafts!).
(def (%ed-propose-linear! (ec : ext-draft-ctx) (dr : ext-draft-req)
                          (cur-pos : :fixnum) (root-tok : :fixnum)
                          (w-req : :fixnum) (eos : :fixnum) (f : spec-tree-frontier))
  (using ((e ec :- ext-draft-ctx)
          (d dr :- ext-draft-req))
    (let ((work-seq (if e.is-ssm? (c-kont-seq-fork d.seq) d.seq))
          (own-fork? e.is-ssm?)
          (added 0))
      (if (not work-seq)
        (values 0 0)
        (dynamic-wind
          void
          (lambda ()
            (let lp ((step 0) (tok root-tok) (par 0))
              (let ((pos (fx+ cur-pos step)))
                (when (and (fx< step w-req) (fx< pos e.max-seq))
                  (c-kont-batch-reset e.bctx)
                  (when (and (fx>= (c-kont-batch-push-unmasked e.bctx work-seq pos tok) 0)
                             (fx= (c-kont-engine-batch-exec e.engine e.bctx e.det-gemm 1) 1))
                    (atomic-fxbox-fetch-add! *ed-draft-steps* 1 (memory-order relaxed))
                    (unless own-fork?
                      (%ed-ensure-cap! dr (fx+ pos 1))
                      (vector-set! d.cached pos tok)
                      (set! d.len (fx+ pos 1)))
                    (let ((nt (c-kont-batch-result-token e.bctx 0)))
                      (when (and (fx>= nt 0) (or (fx< eos 0) (not (fx= nt eos))))
                        (let ((nid (spec-tree-atomic-append! f par nt)))
                          (when (fx> nid 0)
                            (set! added (fx+ added 1))
                            (lp (fx+ step 1) nt nid)))))))))
            (values (if (fx> added 0) 1 0) added))
          (lambda ()
            (when own-fork? (c-kont-seq-release-all work-seq))))))))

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
          (set! root-fork (c-kont-seq-fork d.seq))
          (when (and root-fork (fx< cur-pos e.max-seq))
            (c-kont-batch-reset e.bctx)
            (when (and (fx>= (c-kont-batch-push-unmasked e.bctx root-fork cur-pos root-tok) 0)
                       (fx= (c-kont-engine-batch-exec e.engine e.bctx e.det-gemm 3) 1))
              (atomic-fxbox-fetch-add! *ed-draft-steps* 1 (memory-order relaxed))
              (let* ((top-ids (make-s32vector k-req -1))
                     (top-pr  (make-f32vector k-req 0.0))
                     (got (c-kont-engine-row-topk-s32 e.engine 0 k-req top-ids top-pr)))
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
                        (let ((bf (c-kont-seq-fork root-fork)))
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
                  (c-kont-seq-release-all bf)))
              (clp (fx+ b 1))))
          (when root-fork
            (c-kont-seq-release-all root-fork)
            (set! root-fork #f)))))))

(def (%ed-propose-frontier! st req (cur-pos : :fixnum) (max-w : :fixnum)
                            (max-b : :fixnum) (f : spec-tree-frontier))
  (if (or (fx<= max-w 0) (not (external-draft-active?)))
    (values 0 0)
    (let ((t0 (now-s)))
      (mutex-lock! *ed-mu*)
      (dynamic-wind
        void
        (lambda ()
          (let ((ec *ed-ctx*))
            (if (not ec)
              (values 0 0)
              (using ((e ec :- ext-draft-ctx)
                      (s st :- server-state)
                      (r req :- gen-req))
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
                                             (sq (c-kont-seq-create e.arena mb)))
                                        (and sq
                                             (let ((nd (make-ext-draft-req sq (make-vector (fxmax 64 (fx+ cur-pos 16)) 0) 0)))
                                               (hash-put! e.reqs rid nd)
                                               nd))))))
                        (if (not dr)
                          (begin
                            (atomic-fxbox-fetch-add! *ed-faults* 1 (memory-order relaxed))
                            (values 0 0))
                          (if (not (%ed-sync-req! ec (:- dr ext-draft-req) hbuf cur-pos))
                            (begin
                              (atomic-fxbox-fetch-add! *ed-faults* 1 (memory-order relaxed))
                              (values 0 0))
                            (let* ((eos (c-kont-tok-eos-id s.tok))
                                   (k-eff (fxmax 1 (fxmin e.branch-k (fxmin 4 max-b))))
                                   (w-eff (fxmin max-w (fxmax 0 (fx- e.max-seq cur-pos)))))
                              (let-values (((nb added)
                                            (if (fx= k-eff 1)
                                              (%ed-propose-linear! ec (:- dr ext-draft-req) cur-pos r.last-tok w-eff eos f)
                                              (%ed-propose-topk-tree! ec (:- dr ext-draft-req) cur-pos r.last-tok w-eff k-eff eos f))))
                                (when (fx> added 0)
                                  (atomic-fxbox-fetch-add! *ed-waves* 1 (memory-order relaxed)))
                                (atomic-fxbox-fetch-add! *ed-draft-us*
                                  (inexact->exact (round (* (- (now-s) t0) 1000000.0)))
                                  (memory-order relaxed))
                                (values nb added)))))))))))))
        (lambda ()
          (mutex-unlock! *ed-mu*))))))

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
  (let ((dv (if draft-model (c-kont-model-vocab-size draft-model) 0)))
    (if (not (external-draft-compatible? target-vocab dv target-eos draft-eos))
      #f
      (let* ((tpb (fxmax 1 (c-kont-model-tokens-per-block draft-model)))
             (is-ssm? (fx= (c-kont-model-state-kind draft-model) 2))
             (arena (c-kont-arena-create (fxmax 16 arena-blocks) (c-kont-model-kv-block-bytes draft-model)))
             (mb (fxmax 8 max-batch))
             (ms (fxmax 16 max-seq))
             (eng (and arena (c-kont-engine-create backend draft-model arena mb ms)))
             (bc  (and eng (c-kont-batch-ctx-create draft-model mb ms))))
        (if (not (and arena eng bc))
          (begin
            (when bc (c-kont-batch-ctx-destroy bc))
            (when eng (c-kont-engine-destroy eng))
            (when arena (c-kont-arena-destroy arena))
            #f)
          (begin
            (shutdown-external-draft!)
            (let ((ctx (make-ext-draft-ctx
                         label draft-model arena eng bc owns-model?
                         dv draft-eos tpb ms mb is-ssm?
                         (fxmax 1 (fxmin 4 branch-k))
                         (if (fx= det-gemm 0) 0 1)
                         (make-hash-table))))
              (mutex-lock! *ed-mu*)
              (set! *ed-ctx* ctx)
              (atomic-fxbox-set! *ed-active-flag* 1 (memory-order release))
              (mutex-unlock! *ed-mu*)
              (register-external-draft-provider!
                (make-draft-provider 'external-tiny-draft 'external %ed-propose-frontier!))
              #t)))))))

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
                  (let ((q8-id (c-kont-dtype-parse "q8_0")))
                    (when (fx>= q8-id 0)
                      (c-kont-model-set-kv-dtype dm q8-id)))))
             (tok-path (if (fx= (c-kont-format-probe model-dir) 2)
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

(def (release-external-draft-req! (req-id : :string)) => :void
  (when (external-draft-active?)
    (mutex-lock! *ed-mu*)
    (let ((ec *ed-ctx*))
      (when ec
        (using (e ec :- ext-draft-ctx)
          (let ((dr (hash-get e.reqs req-id)))
            (when dr
              (hash-remove! e.reqs req-id)
              (using (d dr :- ext-draft-req)
                (when d.seq
                  (c-kont-seq-release-all d.seq)
                  (set! d.seq #f))))))))
    (mutex-unlock! *ed-mu*))
  (void))

(def (shutdown-external-draft!) => :void
  (unregister-external-draft-provider!)
  (mutex-lock! *ed-mu*)
  (let ((ec *ed-ctx*))
    (set! *ed-ctx* #f)
    (atomic-fxbox-set! *ed-active-flag* 0 (memory-order release))
    (mutex-unlock! *ed-mu*)
    (when ec
      (using (e ec :- ext-draft-ctx)
        (hash-for-each
          (lambda (_k dr)
            (using (d dr :- ext-draft-req)
              (when d.seq
                (c-kont-seq-release-all d.seq)
                (set! d.seq #f))))
          e.reqs)
        (when e.bctx (c-kont-batch-ctx-destroy e.bctx))
        (when e.engine (c-kont-engine-destroy e.engine))
        (when e.arena (c-kont-arena-destroy e.arena))
        (when (and e.owns-model? e.model) (c-kont-model-destroy e.model)))))
  (void))

(def (external-draft-telemetry)
  (mutex-lock! *ed-mu*)
  (let* ((ec *ed-ctx*)
         (h (if ec
              (using (e ec :- ext-draft-ctx)
                (hash ("attached"         #t)
                      ("model"            e.label)
                      ("vocab_size"       e.vocab-size)
                      ("branch_k"         e.branch-k)
                      ("is_ssm"           e.is-ssm?)
                      ("live_draft_seqs"  (hash-length e.reqs))
                      ("live_draft_slabs" (c-kont-arena-live-blocks e.arena))))
              (hash ("attached"         #f)
                    ("model"            #f)
                    ("vocab_size"       0)
                    ("branch_k"         0)
                    ("is_ssm"           #f)
                    ("live_draft_seqs"  0)
                    ("live_draft_slabs" 0)))))
    (mutex-unlock! *ed-mu*)
    (hash-put! h "hot_path_wired" #t)
    (hash-put! h "waves" (atomic-fxbox-ref *ed-waves* (memory-order acquire)))
    (hash-put! h "draft_steps" (atomic-fxbox-ref *ed-draft-steps* (memory-order acquire)))
    (hash-put! h "sync_tokens" (atomic-fxbox-ref *ed-sync-toks* (memory-order acquire)))
    (hash-put! h "lcp_reused_tokens" (atomic-fxbox-ref *ed-lcp-reused* (memory-order acquire)))
    (hash-put! h "rollbacks" (atomic-fxbox-ref *ed-rollbacks* (memory-order acquire)))
    (hash-put! h "faults" (atomic-fxbox-ref *ed-faults* (memory-order acquire)))
    (hash-put! h "draft_ms_total"
      (/ (exact->inexact (atomic-fxbox-ref *ed-draft-us* (memory-order acquire))) 1000.0))
    h))
