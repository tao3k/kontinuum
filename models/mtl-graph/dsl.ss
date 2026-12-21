;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative Gerbil Scheme Platform Model DSL & Architecture Registry
;;; (`models/mtl-graph/dsl.ss`).
;;;
;;; Adding any new LLM architecture requires ONLY writing a Scheme Top-Level
;;; Model Module (`models/<arch>/module.ss`) that calls `register-model-arch!`
;;; with:
;;;   - `build-graph!`: reads GGUF metadata, allocates buffers, binds tensors,
;;;     and emits generic Metal ops ONCE at model load time;
;;;   - `encode-turns`: turns structured `(role . content)` list into token IDs;
;;;   - `eos-ids`: list of stop token IDs;
;;;   - `clean-raw-piece`: optional byte-level cleanup (e.g. SentencePiece `<0xNN>`/U+2581).
;;; Zero per-model C/ObjC code is needed!

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops atomic-box-get-or-init!)
        :std/sync/concurrent
        (only-in :clan/poo/object .call)
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops
                 hex-decode-byte utf8-trailing-incomplete-bytes utf8-decode-slice)
        (only-in :tao3k/kontinuum/std/contracts/decision-head-session-capability
                 make-decision-head-model-session-capability register-decision-head-model-session-capability!)
        (only-in :tao3k/kontinuum/std/lease/host-uma-process-lease
                 with-acquired-model-uma-lease host-uma-release-model-lease!)
        (only-in :tao3k/kontinuum/runtime/inference-engine/bpe-tokenizer
                 tok-load tok-destroy! tok-encode-into-s32! tok-decode-piece-into-u8!)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-pipeline-objects
                 active-graph-pipeline-profile)
        :tao3k/kontinuum/runtime/wavefront/gguf-mmap-store
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/device-program-waves
        :tao3k/kontinuum/runtime/wavefront/gdn-lineage-pool
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/wavefront/per-expert-sliced-driver
        :tao3k/kontinuum/runtime/wavefront/pre-wired-expert-slab-driver
        (only-in :tao3k/kontinuum/runtime/wavefront/oopp-wave-planner
                 +oopp-prefill-rc-timeout+ oopp-run-prefill-wave! oopp-run-prefill-chunks-async!)
        (only-in :tao3k/kontinuum/runtime/wavefront/geometric-wave-horizon
                 plan-optimal-prefill-chunks)
        :tao3k/kontinuum/runtime/wavefront/device-wave-actuator
        :tao3k/kontinuum/runtime/emmu-kv/shortlist
        :tao3k/kontinuum/models/mtl-graph/session-lineage)

(export
  +mg-none-buf+ +mg-none-w+
  +mg-op-embed+ +mg-op-rmsnorm+ +mg-op-rmsnorm-add+ +mg-op-merge-norm-scale+
  +mg-op-linear+ +mg-op-glu-linear+ +mg-op-qkv-prep+ +mg-op-gqa-attn+
  +mg-op-router-topk+ +mg-op-moe-gu+ +mg-op-moe-down-acc+ +mg-op-shexp-down-add+
  +mg-op-hc-group-rmsnorm+ +mg-op-hc-down-inject+ +mg-op-hc-up-mix+ +mg-op-hc-post-inject+
  +mg-op-ple-gate-conv+ +mg-op-gdn-conv-silu+ +mg-op-gdn-l2norm-qk+ +mg-op-gdn-recurrence+
  +mg-op-lm-head-argmax+ +mg-op-residual-add+ +mg-op-broadcast-concat+
  mg-meta-str mg-meta-u32 mg-meta-f32 mg-meta-u64-vec mg-has-tensor? mg-tensor-info
  mg-alloc-scratch! mg-alloc-decode-scratch! mg-alloc-state! mg-alloc-kv!
  mg-bind-w! mg-bind-w-opt! mg-bind-ple! mg-emit! mg-set-output! mg-copy-buf! mg-register-graph-mtp!
  mg-tok-encode-list mg-parse-turns-wire spm-clean-effective-len mg-clean-spm-bytes
  register-model-arch! registered-model-arches open-model-session model-session-close! model-session-reset!
  model-session-vocab-size model-session-op-count model-session-arch model-session-graph model-session-eos-ids
  model-session-mtp-draft-fn model-session-mtp-advance! model-session-mtp-reset! model-session-mtp-prefill-chunk! model-session-mtp-sync-b1-pre! model-session-mtp-rewind! model-session-ranked-shortlist-core
  +mtp-oopp-max-sync-cap+ +mtp-batched-prefill-sync-cap+ mtp-effective-sync-cap mtp-oopp-final-lslot mtp-oopp-sync-len mtp-oopp-src-off
  model-session-next-input-tok model-session-last-prompt-ids model-session-decode-token->utf8! model-session-decode-tokens->string
  model-session-hidden-size model-session-read-hidden-f32! model-session-encode-text model-session-encode-chat-tokens
  model-session-forward-hidden! model-session-copy-hidden-to-buf! model-session-blit-hidden-to-buf-async!
  current-enable-thinking? model-session-begin-chat! model-session-begin-chat-ex!
  model-session-begin-chat-with-encoded-tokens! model-session-begin-chat-with-prefix!
  model-session-begin-chat-with-encoded-prefix! model-session-continue-encoded-from-lcp!
  model-session-ephemeral-tail-len model-session-turn-boundary-tokens model-session-continue-encoded-with-anchor!
  model-session-prefill-delta! with-prefill-chunk-cap model-session-inject-tokens!
  model-session-attach-gdn-pool! model-session-gdn-pool model-session-snapshot-slot!
  model-session-rewind-slot-with-role-update! model-session-next-piece!
  mtl-graph-dsl-fault-count reset-mtl-graph-dsl-fault-count!)
(def *mtl-graph-dsl-fault-count* (make-atomic-fxbox 0)) (def (mtl-graph-dsl-fault-count) => :fixnum (atomic-fxbox-ref *mtl-graph-dsl-fault-count* (memory-order acquire))) (def (reset-mtl-graph-dsl-fault-count!) => :void (atomic-fxbox-set! *mtl-graph-dsl-fault-count* 0 (memory-order release)) (void)) (def (%mtl-graph-dsl-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *mtl-graph-dsl-fault-count* 1 (memory-order relaxed)) #f) (def (%mtl-graph-dsl-record-fault-empty-str! _e) => :string (atomic-fxbox-fetch-add! *mtl-graph-dsl-fault-count* 1 (memory-order relaxed)) "")

(def current-enable-thinking? (make-parameter #t))
(def *prefill-chunk-size* (make-parameter 2048))
(def (with-prefill-chunk-cap cap thunk)
  (parameterize ((*prefill-chunk-size* (max 1 (min 2048 cap)))) (thunk)))

(def (mg-meta-str store key (default-val ""))
  (gguf-mmap-store-meta-str store key default-val))

(def (mg-meta-u32 store key default-val)
  (gguf-mmap-store-meta-u32 store key default-val))

(def (mg-meta-f32 store key default-val)
  (gguf-mmap-store-meta-f32 store key default-val))

(def (mg-meta-u64-vec store key (max-n 64))
  (gguf-mmap-store-meta-u64-vec store key max-n))

(def (mg-has-tensor? store name)
  (gguf-mmap-store-has-tensor? store name))

(def (mg-tensor-info store name)
  ;; Returns #(ggml_type ne0 ne1 ne2 n_elems) or #f.
  (gguf-mmap-store-tensor-info store name))

(def (mg-alloc-scratch! g n-bytes)        (gpu-prog-alloc-buf! g n-bytes 0))
(def (mg-alloc-decode-scratch! g n-bytes) (gpu-prog-alloc-decode-buf! g n-bytes 0))
(def (mg-alloc-state! g n-bytes)          (gpu-prog-alloc-buf! g n-bytes 1))
(def (mg-alloc-kv! g n-bytes)      (gpu-prog-alloc-buf! g n-bytes 2))

(def (mg-bind-w! g name)
  (let ((id (gpu-prog-bind-weight! g name)))
    (when (< id 0) (error "mg-bind-w!: missing GGUF tensor" name))
    id))

(def (mg-bind-w-opt! g name) (gpu-prog-bind-weight! g name))

(def (mg-bind-ple! g name target-buf n-heads head-dim eos-id params-u64)
  (gpu-prog-bind-ple! g name target-buf n-heads head-dim eos-id params-u64))

(def (mg-emit! g op-kind bufs weights (u-params '()) (f-params '()))
  (let ((rc (gpu-prog-append-op! g op-kind bufs weights u-params f-params)))
    (unless (= rc 0) (error "mg-emit! failed" op-kind rc))
    rc))

(def (mg-set-output! g logits-buf out-tok-buf out-val-buf vocab-size)
  (gpu-prog-set-output! g logits-buf out-tok-buf out-val-buf vocab-size))

;; -------------------------------------------------------------------------
;; Tokenizer & Wire Format Utilities (100% Scheme-owned)
;; -------------------------------------------------------------------------
;; Pure-Scheme streaming UTF-8 multi-byte prefix buffer flush.
(def (%mg-utf8-flush! (pend : :u8vector) (plen : :u32vector) (raw : :u8vector) (rlen : :fixnum) (is-eos : :fixnum) (out : :u8vector)) => :fixnum
  (let* ((pl (fxmin 7 (u32vector-ref plen 0))) (tot (fx+ pl rlen)) (cap (u8vector-length out)) (tmp (make-u8vector tot 0)))
    (let c1 ((i 0)) (when (fx< i pl) (u8vector-set! tmp i (u8vector-ref pend i)) (c1 (fx+ i 1))))
    (let c2 ((i 0)) (when (fx< i rlen) (u8vector-set! tmp (fx+ pl i) (u8vector-ref raw i)) (c2 (fx+ i 1))))
    (let* ((tail (if (fx= tot 0) 0 (utf8-trailing-incomplete-bytes tmp tot)))
           (emit (fxmin cap (fx- tot tail)))
           (keep (if (fx= is-eos 0) tail 0)))
      (let ce ((i 0)) (when (fx< i emit) (u8vector-set! out i (u8vector-ref tmp i)) (ce (fx+ i 1))))
      (let cp ((i 0)) (when (fx< i keep) (u8vector-set! pend i (u8vector-ref tmp (fx+ (fx- tot tail) i))) (cp (fx+ i 1))))
      (u32vector-set! plen 0 keep)
      emit)))

(def (mg-tok-encode-list tok text)
  (if (or (not (string? text)) (= (string-length text) 0)) '()
    (let* ((cap (max 64 (+ (* 4 (string-length text)) 32))) (buf (make-s32vector cap 0))
           (n (tok-encode-into-s32! tok text buf cap)))
      (if (<= n 0) '()
        (let lp ((i 0) (acc '())) (if (>= i n) (reverse acc) (lp (+ i 1) (cons (s32vector-ref buf i) acc))))))))

(def (mg-parse-turns-wire turns-wire)
  ;; Parses `\x01<role>\x02<content>...` into list of `(role . content)` pairs.
  (let ((len (string-length turns-wire)))
    (if (and (> len 0) (= (char->integer (string-ref turns-wire 0)) 1))
      (let lp ((i 0) (acc '()))
        (if (or (>= i len) (not (= (char->integer (string-ref turns-wire i)) 1)))
          (reverse acc)
          (let ((sep (let f ((j (+ i 1)))
                       (cond ((>= j len) #f)
                             ((= (char->integer (string-ref turns-wire j)) 2) j)
                             (else (f (+ j 1)))))))
            (if (not sep)
              (reverse acc)
              (let* ((role (substring turns-wire (+ i 1) sep))
                     (nxt  (let f ((j (+ sep 1)))
                             (cond ((>= j len) len)
                                   ((= (char->integer (string-ref turns-wire j)) 1) j)
                                   (else (f (+ j 1))))))
                     (content (substring turns-wire (+ sep 1) nxt)))
                (lp nxt (cons (cons role content) acc)))))))
      (list (cons "user" turns-wire)))))

;; Pure Lean-bound SentencePiece byte-clean length clamp (`EC-2`, `spmCleanEffectiveLen`):
;; guarantees every read index `i < eff-len` stays strictly `< (u8vector-length raw-u8)`
;; even when `tok-decode-piece-into-u8!` reports an untruncated piece length > buffer capacity.
(def (spm-clean-effective-len (raw-len : :fixnum) (buf-cap : :fixnum)) => :fixnum
  (fxmax 0 (fxmin raw-len (fxmax 0 buf-cap))))

(def (mg-clean-spm-bytes raw-u8 raw-len)
  ;; Decodes SentencePiece `<0xNN>` byte fallback via `Std.Ops` (`hex-decode-byte`) and maps U+2581 -> space.
  (let ((eff-len (spm-clean-effective-len raw-len (u8vector-length raw-u8))))
    (if (and (= eff-len 6)
             (= (u8vector-ref raw-u8 0) 60)  ;; '<'
             (= (u8vector-ref raw-u8 1) 48)  ;; '0'
             (= (u8vector-ref raw-u8 2) 120) ;; 'x'
             (= (u8vector-ref raw-u8 5) 62)) ;; '>'
      (let ((bv (with-catch %mtl-graph-dsl-record-fault-false!
                            (lambda ()
                              (hex-decode-byte
                                (string (integer->char (u8vector-ref raw-u8 3))
                                        (integer->char (u8vector-ref raw-u8 4)))
                                0)))))
        (if bv
          (values (u8vector bv) 1)
          (values raw-u8 eff-len)))
      (let ((out (make-u8vector eff-len 0)))
        (let lp ((i 0) (o 0))
          (cond
           ((>= i eff-len) (values out o))
           ((and (<= (+ i 3) eff-len)
                 (= (u8vector-ref raw-u8 i) #xE2)
                 (= (u8vector-ref raw-u8 (+ i 1)) #x96)
                 (= (u8vector-ref raw-u8 (+ i 2)) #x81))
            (u8vector-set! out o 32)
            (lp (+ i 3) (+ o 1)))
           (else
            (u8vector-set! out o (u8vector-ref raw-u8 i))
            (lp (+ i 1) (+ o 1)))))))))

;; -------------------------------------------------------------------------
;; Wait-Free CAS COW Model Architecture Registry & Runtime Session
;; -------------------------------------------------------------------------
(def +model-arch-registry-box+ (make-atomic-box (make-hash-table)))

(def (register-model-arch! arch-name builder-fn)
  (let retry ()
    (let* ((cur (atomic-box-ref +model-arch-registry-box+ (memory-order acquire)))
           (nxt (hash-copy cur)))
      (hash-put! nxt arch-name builder-fn)
      (unless (eq? (atomic-box-compare-and-swap! +model-arch-registry-box+ cur nxt
                                                 (memory-order acquire-release))
                   cur)
        (retry)))))

(def (registered-model-arches)
  (hash-keys (atomic-box-ref +model-arch-registry-box+ (memory-order acquire))))

;; Session layout (mutable vector):
;;   0: arch-name (string)
;;   1: store (kont_mtl_store_t*)
;;   2: graph (kont_mtl_graph_t*)
;;   3: tok   (kont_tokenizer_t*)
;;   4: encode-turns-fn (tok turns-list -> list of int32 token ids)
;;   5: eos-ids (list of int32)
;;   6: clean-bytes-fn (raw-u8 raw-len -> (values clean-u8 clean-len))
;;   7: next-input-tok (int32)
;;   8: has-pending? (bool)
;;   9: finished? (bool)
;;  10: utf8-pend-u8 (u8vector len 8)
;;  11: utf8-pend-len (u32vector len 1)
(def +graph-mtp-hooks+ (make-concurrent-table 16 eq? eq?-hash))
(def +session-uma-leases+ (make-concurrent-table 16 eq? eq?-hash))

(def (mg-copy-buf! src-g src-buf src-off dst-g dst-buf dst-off n-bytes)
  (gpu-prog-copy-buf! src-g src-buf src-off dst-g dst-buf dst-off n-bytes))

;; Register optional native MTP hooks
;; `(vector draft-fn advance-fn reset-fn close-fn [seed-tok-fn] [prefill-chunk-fn])` for `g`.
(def (mg-register-graph-mtp! g draft-fn advance-fn reset-fn close-fn
                             (seed-tok-fn #f) (prefill-chunk-fn #f) (sync-b1-pre-fn #f) (rewind-fn #f))
  (concurrent-table-set! +graph-mtp-hooks+ g
                         (vector draft-fn advance-fn reset-fn close-fn seed-tok-fn prefill-chunk-fn sync-b1-pre-fn rewind-fn)))

(def (%make-raw-piece-decoder tok clean-bytes-fn)
  (let ((raw-tmp (make-u8vector 256 0)))
    (lambda (tid out-u8)
      (let ((rlen (spm-clean-effective-len (tok-decode-piece-into-u8! tok tid raw-tmp) (u8vector-length raw-tmp))))
        (if (<= rlen 0)
          0
          (if clean-bytes-fn
            (let-values (((cb cl) (clean-bytes-fn raw-tmp rlen)))
              (let ((n (min cl (u8vector-length out-u8))))
                (when (> n 0) (subu8vector-move! cb 0 n out-u8 0))
                n))
            (let ((n (min rlen (u8vector-length out-u8))))
              (subu8vector-move! raw-tmp 0 n out-u8 0)
              n)))))))

;; SSOT EOS sanitizer (`FourDimLiveServingAndTokenBudgetSafety.lean` Thm FDLS-10 &
;; `[RED-NEG-FDLS-5]`): drops single-byte printable ASCII mis-tags (e.g. Qwen3.5 `"`
;; at token ID `1`) whenever at least one special EOS token remains.
(def (%sanitize-session-eos-ids tok raw-eos)
  (if (not (and tok (pair? raw-eos)))
    raw-eos
    (let* ((tmp  (make-u8vector 64 0))
           (kept (let lp ((xs raw-eos) (acc '()))
                   (if (null? xs)
                     (reverse acc)
                     (let* ((id   (car xs))
                            (rlen (if (and (fixnum? id) (fx>= id 0))
                                    (tok-decode-piece-into-u8! tok id tmp)
                                    0))
                            (p1?  (and (fx= rlen 1)
                                       (let ((b (u8vector-ref tmp 0)))
                                         (and (fx>= b 32) (fx<= b 126))))))
                       (lp (cdr xs) (if p1? acc (cons id acc))))))))
      (if (pair? kept) kept raw-eos))))

(def (%open-model-session-impl gguf-path max-seq-len tok-gguf-path resolve-builder req-sliced?)
  (with-acquired-model-uma-lease gguf-path max-seq-len
    (lambda (uma-hdl)
      (let ((store (gguf-mmap-store-open gguf-path)))
        (unless store (error "open-model-session: gguf-mmap-store-open failed" gguf-path))
        (if (and req-sliced? (not (gguf-store-supports-per-expert-sliced? store)))
          (begin (gguf-mmap-store-close! store) (host-uma-release-model-lease! uma-hdl)
                 (%open-model-session-impl gguf-path max-seq-len tok-gguf-path resolve-builder #f))
          (let* ((arch (mg-meta-str store "general.architecture" ""))
                 (builder (or (and resolve-builder (resolve-builder arch))
                              (hash-get (atomic-box-ref +model-arch-registry-box+ (memory-order acquire)) arch))))
            (unless builder (gguf-mmap-store-close! store)
              (error "open-model-session: unregistered GGUF general.architecture" arch (registered-model-arches)))
            (let* ((tok-path (or tok-gguf-path gguf-path))
                   ;; Overlap pure-CPU `tok-load` (~1.4s on 256K-vocab models) with GPU program
                   ;; creation, Metal library staging, graph build, and slab driver finalize.
                   (tok-th   (spawn (lambda ()
                                      (with-catch (lambda (e) (cons 'err e))
                                                  (lambda () (cons 'ok (tok-load tok-path)))))))
                   (g        (gpu-prog-create store max-seq-len)))
              (unless g
                (let ((tr (thread-join! tok-th)))
                  (when (and (pair? tr) (eq? (car tr) 'ok) (cdr tr))
                    (tok-destroy! (cdr tr))))
                (gguf-mmap-store-close! store)
                (error "open-model-session: failed to create device program" gguf-path arch))
              (.call (active-graph-pipeline-profile) .stage-libraries! g)
              (let* ((use-pool? (and req-sliced? (gguf-header-requests-pre-wired-pool? gguf-path)))
                     (pdrv      (and use-pool? (pre-wired-expert-slab-driver-create g store gguf-path)))
                     (sdrv      (and req-sliced? (not use-pool?) (per-expert-sliced-driver-create g store))))
                (let-values (((encode-turns-fn raw-eos-ids clean-bytes-fn)
                              (cond
                                (pdrv
                                 (parameterize ((current-gpu-prog-bind-weight-hook (pre-wired-expert-slab-driver-bind-hook pdrv)))
                                   (builder store g max-seq-len)))
                                (sdrv
                                 (parameterize ((current-gpu-prog-bind-weight-hook (per-expert-sliced-driver-bind-hook sdrv)))
                                   (builder store g max-seq-len)))
                                (else
                                 (builder store g max-seq-len)))))
                  (let* ((_ (gpu-prog-reset! g))
                         (mtp (concurrent-table-ref +graph-mtp-hooks+ g #f))
                         (tenc (make-metal-tape-encoder g DispatchPolicy.)))
                    (when pdrv (pre-wired-expert-slab-driver-finalize! pdrv tenc))
                    (when sdrv (per-expert-sliced-driver-finalize! sdrv tenc))
                    (let* ((tr  (thread-join! tok-th))
                           (tok (and (pair? tr) (eq? (car tr) 'ok) (cdr tr))))
                      (unless tok
                        (when pdrv (pre-wired-expert-slab-driver-close! pdrv))
                        (when sdrv (per-expert-sliced-driver-close! sdrv))
                        (gpu-prog-close! g)
                        (gguf-mmap-store-close! store)
                        (if (and (pair? tr) (eq? (car tr) 'err))
                          (raise (cdr tr))
                          (error "open-model-session: failed to create tokenizer" tok-path arch)))
                      (let ((eos-ids (%sanitize-session-eos-ids tok raw-eos-ids)))
                        (when mtp
                          (concurrent-table-delete! +graph-mtp-hooks+ g)
                          (when (and (> (vector-length mtp) 4) (vector-ref mtp 4))
                            ((vector-ref mtp 4) (%make-raw-piece-decoder tok clean-bytes-fn))))
                        (let ((sess (vector arch store g tok encode-turns-fn eos-ids clean-bytes-fn 0 #f #f
                                            (make-u8vector 8 0) (make-u32vector 1 0) '() mtp tenc (make-atomic-box #f)
                                            (vector (make-u32vector 4 0) (make-s32vector 1 0) (make-s32vector 1 -1)
                                                    (make-u32vector 4 0) (make-u8vector 256 0)))))
                          (concurrent-table-set! +session-uma-leases+ sess uma-hdl) sess)))))))))))
    per-expert-sliced-gpu?: req-sliced?))

(def (open-model-session gguf-path (max-seq-len 2048) (tok-gguf-path #f) (resolve-builder #f))
  (%open-model-session-impl gguf-path max-seq-len tok-gguf-path resolve-builder
                            (gguf-header-requests-per-expert-sliced? gguf-path)))

(def (model-session-close! sess)
  (when (vector? sess)
    (let ((pool (concurrent-table-ref +session-gdn-pools+ sess #f)))
      (when pool (concurrent-table-delete! +session-gdn-pools+ sess) (gdn-pool-drain-tickets! pool)))
    (let ((mtp (and (> (vector-length sess) 13) (vector-ref sess 13))))
      (when mtp ((vector-ref mtp 3)) (vector-set! sess 13 #f)))
    (when (vector-ref sess 3) (tok-destroy! (vector-ref sess 3)) (vector-set! sess 3 #f))
    (when (vector-ref sess 2)
      (let ((p (pre-wired-expert-slab-driver-for-prog (vector-ref sess 2)))) (when p (pre-wired-expert-slab-driver-close! p)))
      (let ((d (per-expert-sliced-driver-for-prog (vector-ref sess 2)))) (when d (per-expert-sliced-driver-close! d)))
      (gpu-prog-close! (vector-ref sess 2)) (vector-set! sess 2 #f))
    (when (vector-ref sess 1) (gguf-mmap-store-close! (vector-ref sess 1)) (vector-set! sess 1 #f))
    (let ((uma-hdl (concurrent-table-ref +session-uma-leases+ sess #f)))
      (when uma-hdl (concurrent-table-delete! +session-uma-leases+ sess) (host-uma-release-model-lease! uma-hdl)))))

(def (model-session-reset! sess)
  (let ((pool (concurrent-table-ref +session-gdn-pools+ sess #f)))
    (when pool (gdn-pool-drain-tickets! pool)))
  (gpu-prog-reset! (vector-ref sess 2))
  (let ((mtp (and (> (vector-length sess) 13) (vector-ref sess 13))))
    (when mtp ((vector-ref mtp 2))))
  (vector-set! sess 7 0)
  (vector-set! sess 8 #f)
  (vector-set! sess 9 #f)
  (u32vector-set! (vector-ref sess 11) 0 0))

(def (model-session-vocab-size sess)      (gpu-prog-vocab-size (vector-ref sess 2)))
(def (model-session-op-count sess)        (gpu-prog-op-count (vector-ref sess 2)))
(def (model-session-arch sess)            (vector-ref sess 0))
(def (model-session-graph sess)           (vector-ref sess 2))
(def (model-session-eos-ids sess)         (vector-ref sess 5))
(def (model-session-mtp-draft-fn sess)
  (let ((mtp (and (> (vector-length sess) 13) (vector-ref sess 13))))
    (and mtp (vector-ref mtp 0))))
(def (model-session-mtp-advance! sess n-acc last-slot . rest)
  (let ((mtp (and (> (vector-length sess) 13) (vector-ref sess 13))))
    (when mtp (apply (vector-ref mtp 1) n-acc last-slot rest))))
(def (model-session-mtp-reset! sess . rest)
  (let ((mtp (and (> (vector-length sess) 13) (vector-ref sess 13))))
    (when mtp (apply (vector-ref mtp 2) rest))))
(def (model-session-mtp-prefill-chunk! sess next-toks-s32 n-toks chunk-pos0 (final-lslot -1))
  (let* ((mtp (and (> (vector-length sess) 13) (vector-ref sess 13)))
         (pf  (and mtp (> (vector-length mtp) 5) (vector-ref mtp 5))))
    (when pf (pf next-toks-s32 n-toks chunk-pos0 final-lslot))))
(def (model-session-mtp-sync-b1-pre! sess cur-tok)
  (let* ((mtp (and (> (vector-length sess) 13) (vector-ref sess 13)))
         (sf  (and mtp (> (vector-length mtp) 6) (vector-ref mtp 6))))
    (when sf (sf cur-tok))))
(def (model-session-mtp-rewind! sess target-base-pos (target-last-slot -1))
  (let* ((mtp (and (> (vector-length sess) 13) (vector-ref sess 13)))
         (rf  (and mtp (> (vector-length mtp) 7) (vector-ref mtp 7))))
    (when rf (rf target-base-pos target-last-slot))))

(def (model-session-ranked-shortlist-core sess (cap 8192) (cjk-ratio 0.58) (ascii-ratio 0.28))
  (let ((b (and (fx= cap 8192) (= cjk-ratio 0.58) (= ascii-ratio 0.28)
                (> (vector-length sess) 15) (vector-ref sess 15)))
        (build-core
          (lambda ()
            (let ((vocab (model-session-vocab-size sess)))
              (emmu-shortlist-build-ranked-core
                vocab (min vocab cap)
                (%make-raw-piece-decoder (vector-ref sess 3) (vector-ref sess 6))
                cjk-ratio ascii-ratio (model-session-eos-ids sess))))))
    (if b
      (atomic-box-get-or-init! b build-core)
      (build-core))))
(def (model-session-next-input-tok sess)  (vector-ref sess 7))
(def (model-session-last-prompt-ids sess) (vector-ref sess 12))

;; Decode a single verified token ID into sanitized UTF-8 bytes (`out-u8`), buffering
;; incomplete trailing multi-byte UTF-8 prefixes across BPE/SentencePiece CJK tokens.
(def (model-session-decode-token->utf8! sess tok-id is-eos? out-u8)
  (let ((tok   (vector-ref sess 3))
        (clean (vector-ref sess 6))
        (pend  (vector-ref sess 10))
        (plen  (vector-ref sess 11)))
    (if is-eos?
      (%mg-utf8-flush! pend plen (make-u8vector 0) 0 1 out-u8)
      (let* ((raw-buf (make-u8vector 256 0))
             (raw-len (spm-clean-effective-len (tok-decode-piece-into-u8! tok tok-id raw-buf) (u8vector-length raw-buf))))
        (let-values (((c-buf c-len) (if clean (clean raw-buf raw-len) (values raw-buf raw-len))))
          (%mg-utf8-flush! pend plen c-buf c-len 0 out-u8))))))

;; Stateless token-list -> UTF-8 string decoder (does not touch session stream buffers).
(def (model-session-decode-tokens->string sess toks)
  (let* ((dec (%make-raw-piece-decoder (vector-ref sess 3) (vector-ref sess 6)))
         (buf (make-u8vector 256 0)))
    (let lp ((xs toks) (chunks '()) (tot 0))
      (if (null? xs)
        (let ((all (make-u8vector tot 0)))
          (let cp ((cs (reverse chunks)) (off 0))
            (when (pair? cs)
              (let* ((c (car cs)) (n (u8vector-length c)))
                (subu8vector-move! c 0 n all off)
                (cp (cdr cs) (+ off n)))))
          (utf8-decode-slice all 0 tot))
        (let ((n (dec (car xs) buf)))
          (if (<= n 0)
            (lp (cdr xs) chunks tot)
            (let ((cp (make-u8vector n 0)))
              (subu8vector-move! buf 0 n cp 0)
              (lp (cdr xs) (cons cp chunks) (+ tot n)))))))))

(def (model-session-begin-chat-with-encoded-tokens! sess ids-list)
  (model-session-reset! sess)
  (let* ((g        (vector-ref sess 2))
         (max-seq  (gpu-prog-max-seq g))
         (cap      (max 64 (- max-seq 64)))
         (n        (min cap (if (list? ids-list) (length ids-list) 0))))
    (if (<= n 0)
      -3
      (let ((s32 (make-s32vector n 0)))
        (let lp ((xs ids-list) (i 0))
          (when (< i n)
            (s32vector-set! s32 i (car xs))
            (lp (cdr xs) (+ i 1))))
        (let* ((pids (let cp ((i 0) (acc '()))
                       (if (>= i n) (reverse acc)
                           (cp (+ i 1) (cons (s32vector-ref s32 i) acc)))))
               (mtp  (and (> (vector-length sess) 13) (vector-ref sess 13)))
               (mtp-pf (and mtp (> (vector-length mtp) 5) (vector-ref mtp 5)))
               (tenc (and (> (vector-length sess) 14) (vector-ref sess 14)))
               (chunk-cfg (*prefill-chunk-size*))
               (chunk-sz  (max 1 (min 2048 (if (> chunk-cfg 0) chunk-cfg 1))))
               (piece-fn  (and (vector-ref sess 3) (%make-raw-piece-decoder (vector-ref sess 3) (vector-ref sess 6))))
               (n-pf (- n 1)))
          (vector-set! sess 12 pids)
          (when mtp ((vector-ref mtp 2) pids))
          (let ((rc (if (<= n-pf 0)
                      0
                      (let ((chunks (plan-optimal-prefill-chunks n-pf chunk-sz)))
                        (if (not mtp-pf)
                          (oopp-run-prefill-chunks-async! g tenc s32 0 chunks n-pf piece-fn)
                          (let* ((nops (gpu-prog-op-count g))
                                 (cin  (make-s32vector chunk-sz 0))
                                 (min2 (make-s32vector chunk-sz 0))
                                 (cout (make-s32vector chunk-sz -1))
                                 (st4  (make-u32vector 4 0)))
                            (let lp ((cs chunks) (c0 0))
                              (if (null? cs)
                                0
                                (let* ((cb (car cs)) (last-chunk? (null? (cdr cs))))
                                  (do ((j 0 (+ j 1))) ((= j cb))
                                    (s32vector-set! cin j (s32vector-ref s32 (+ c0 j))))
                                  (let* ((r0 (gpu-prog-begin-wave! g cin cb 0 #f))
                                         (tk (if (= r0 0) (graph-tape-submit-range! tenc 0 nops cb c0 0 0) -1))
                                         (r1 (if (>= tk 0) (gpu-prog-wait-ticket! g tk) -1))
                                         (wrc (if (= r1 0) (gpu-prog-end-wave! g cb 0 1 cout st4) -4)))
                                    (if (not (= wrc 0))
                                      -4
                                      (let ((mc (min cb (max 0 (- (- n 2) c0)))))
                                        (when (> mc 0)
                                          (do ((j 0 (+ j 1))) ((= j mc))
                                            (s32vector-set! min2 j (s32vector-ref s32 (+ c0 j 1)))))
                                        (mtp-pf min2 mc c0 (if last-chunk? (- cb 1) -1))
                                        (lp (cdr cs) (+ c0 cb))))))))))))))
            (if (= rc 0)
              (begin
                (vector-set! sess 7 (s32vector-ref s32 (- n 1)))
                (vector-set! sess 8 #t)
                (vector-set! sess 9 #f)
                n)
              -4)))))))

(def (%mg-replace-space-spm s)
  (let* ((u (string->utf8 s)) (n (u8vector-length u)))
    (let lp ((i 0) (acc '()))
      (if (>= i n) (utf8->string (list->u8vector (reverse acc)))
        (let ((b (u8vector-ref u i)))
          (lp (+ i 1) (if (= b 32) (cons #x81 (cons #x96 (cons #xE2 acc))) (cons b acc))))))))
(def (model-session-encode-text sess text)
  (let ((tok (vector-ref sess 3)))
    (if (and tok (string? text)) (mg-tok-encode-list tok (if (vector-ref sess 6) (%mg-replace-space-spm text) text)) '())))

(def (model-session-begin-chat! sess turns-wire)
  (let* ((tok      (vector-ref sess 3))
         (enc-fn   (vector-ref sess 4))
         (turns    (mg-parse-turns-wire turns-wire))
         (ids-list (enc-fn tok turns)))
    (model-session-begin-chat-with-encoded-tokens! sess ids-list)))

;; Locate the final post-RMSNorm hidden-state buffer (`b-h`) feeding `+mg-op-lm-head-argmax+`.
(def (%session-lmhead-hidden-info sess)
  (let* ((g    (vector-ref sess 2))
         (nops (gpu-prog-op-count g))
         (op   (make-u32vector 40 0)))
    (let lp ((i (- nops 1)))
      (if (< i 0)
        (values -1 0)
        (begin
          (gpu-prog-read-op g i op)
          (if (= (u32vector-ref op 0) +mg-op-lm-head-argmax+)
            (values (u32vector-ref op 1) (u32vector-ref op 26))
            (lp (- i 1))))))))

(def (model-session-hidden-size sess)
  (let-values (((_buf hdim) (%session-lmhead-hidden-info sess)))
    hdim))

;; Read the live post-RMSNorm backbone hidden state (`H` floats, row 0) directly off Metal UMA!
;; Returns the number of floats read (`H`), or `-1` if unavailable.
(def (model-session-read-hidden-f32! sess out-f32 (row-idx 0))
  (let-values (((hbuf hdim) (%session-lmhead-hidden-info sess)))
    (if (or (< hbuf 0) (<= hdim 0) (< (f32vector-length out-f32) hdim))
      -1
      (let ((g (vector-ref sess 2)))
        (gpu-prog-read-f32! g hbuf (* row-idx hdim 4) out-f32 hdim)
        hdim))))

;; Encode a ChatML turns-wire string into the model's exact prompt token ID list
;; without mutating GPU state (used by M23 prefix-anchor matching).
(def (model-session-encode-chat-tokens sess turns-wire (enable-thinking? #f))
  (parameterize ((current-enable-thinking? enable-thinking?))
    (let* ((tok    (vector-ref sess 3))
           (enc-fn (vector-ref sess 4))
           (turns  (mg-parse-turns-wire turns-wire)))
      (enc-fn tok turns))))

;; M22: Pure backbone forward pass (`run-lmhead = 0`) over `tok-ids` leaving `b-h[last-row]` intact.
(def (model-session-forward-hidden! sess tok-ids (chunk-sz 64))
  (let* ((g (vector-ref sess 2)) (tenc (vector-ref sess 14)) (nops (gpu-prog-op-count g))
         (s32 (cond ((s32vector? tok-ids) tok-ids)
                    ((list? tok-ids)
                     (let* ((len (length tok-ids)) (v (make-s32vector len 0)))
                       (let lp ((xs tok-ids) (i 0)) (when (< i len) (s32vector-set! v i (car xs)) (lp (cdr xs) (+ i 1)))) v))
                    (else (error "model-session-forward-hidden!: expected list or s32vector" tok-ids))))
         (n (s32vector-length s32)))
    (if (<= n 0) (values -1 0 0)
      (let* ((chunk (max 1 (min 64 chunk-sz))) (chunks (plan-optimal-prefill-chunks n chunk))
             (cin (make-s32vector chunk 0)) (cout (make-s32vector chunk -1)) (st4 (make-u32vector 4 0)) (last-cb 1))
        (let lp ((cs chunks) (c0 0))
          (when (pair? cs)
            (let ((cb (car cs)) (pos0 (gpu-prog-pos g)))
              (set! last-cb cb)
              (do ((j 0 (+ j 1))) ((= j cb)) (s32vector-set! cin j (s32vector-ref s32 (+ c0 j))))
              (let* ((r0 (gpu-prog-begin-wave! g cin cb 0 #f))
                     (tk (if (= r0 0) (graph-tape-submit-range! tenc 0 nops cb pos0 0 0) -1))
                     (r1 (if (>= tk 0) (gpu-prog-wait-ticket! g tk) -1))
                     (r2 (if (= r1 0) (gpu-prog-end-wave! g cb 0 1 cout st4) -1)))
                (unless (= r2 0) (error "model-session-forward-hidden!: GPU wave failed" r0 tk r1 r2)))
              (lp (cdr cs) (+ c0 cb)))))
        (vector-set! sess 8 #t) (vector-set! sess 9 #f)
        (let-values (((hbuf hdim) (%session-lmhead-hidden-info sess))) (values hbuf (- last-cb 1) hdim))))))

;; M22: Zero-copy GPU-to-GPU UMA hidden-state handoff directly from backbone `b-h[row-idx]`
;; into `dst-buf` at `dst-byte-off` on the same `MTLDevice` (0 host f32vector round-trips!).
(def (model-session-copy-hidden-to-buf! sess row-idx dst-buf dst-byte-off)
  (let-values (((hbuf hdim) (%session-lmhead-hidden-info sess)))
    (if (or (< hbuf 0) (<= hdim 0) (< dst-buf 0))
      -1
      (let* ((g      (vector-ref sess 2))
             (nb     (* hdim 4))
             (src-off (* row-idx nb)))
        (gpu-prog-copy-buf! g hbuf src-off g dst-buf dst-byte-off nb)))))

;; M30: Queue-ordered async GPU-to-GPU hidden-state handoff (`KONT_GPU_DISP_BLIT_COPY`)
;; directly on the session's serial `MTLCommandQueue` (0 host roundtrips, 0 CPU wait!).
(def (model-session-blit-hidden-to-buf-async! sess row-idx dst-buf dst-byte-off)
  (let-values (((hbuf hdim) (%session-lmhead-hidden-info sess)))
    (if (or (< hbuf 0) (<= hdim 0) (< dst-buf 0))
      -1
      (let* ((pool    (model-session-gdn-pool sess))
             (nb      (* hdim 4))
             (src-off (* row-idx nb)))
        (gdn-pool-blit-copy-async! pool hbuf src-off dst-buf dst-byte-off nb)))))

(def (model-session-begin-chat-ex! sess turns-wire (enable-thinking? #t))
  (parameterize ((current-enable-thinking? enable-thinking?))
    (model-session-begin-chat! sess turns-wire)))

;; Unified 2-phase prefill/continuation supporting pre-think monotonic multi-turn
;; GDN+KV anchor snapshotting (`start-pos <= anchor-len <= n - 1`).
;; Model-agnostic chat-template boundary probe: returns `(values eph-tail-len close-toks bos-len)`
;; with ZERO hardcoded token IDs (works identically across Qwen35/Qwen4, Gemma-4, and ChatML).
(def (model-session-turn-boundary-tokens sess (enable-thinking? #f))
  (let* ((a    (model-session-encode-chat-tokens sess "" enable-thinking?))
         (b    (model-session-encode-chat-tokens sess "\x01;assistant\x02;" enable-thinking?))
         (u    (model-session-encode-chat-tokens sess "\x01;user\x02;x" enable-thinking?))
         (la   (length a))
         (lb   (length b))
         (bos? (and (> la 0) (> lb la) (pair? u) (= (car a) (car u))
                    (not (= (car a) (list-ref b (- lb la))))))
         (blen (if bos? 1 0))
         (lcp  (let lp ((xs a) (ys b) (k 0))
                 (if (or (null? xs) (null? ys) (not (= (car xs) (car ys))))
                   k (lp (cdr xs) (cdr ys) (+ k 1)))))
         (eph  (max 0 (- la lcp)))
         (cend (max lcp (- lb (- la blen))))
         (ctok (let drop ((xs b) (i 0))
                 (if (or (>= i lcp) (null? xs))
                   (let tk ((c xs) (k (- cend lcp)) (acc '()))
                     (if (or (<= k 0) (null? c)) (reverse acc) (tk (cdr c) (- k 1) (cons (car c) acc))))
                   (drop (cdr xs) (+ i 1))))))
    (values eph ctok blen)))

(def (model-session-ephemeral-tail-len sess (enable-thinking? #f))
  (let-values (((eph _ct _bl) (model-session-turn-boundary-tokens sess enable-thinking?)))
    eph))

;; OOPP async mega-wave delta prefill starting at current `gpu-prog-pos`.
;; Prefills `s32-vec[start-off .. start-off + len)` (or a list of token IDs)
;; up to `total-pf` using the N=2 async OOPP ticket ring without resetting state.
(def (model-session-prefill-delta! sess tok-seq (total-pf-opt #f))
  (let* ((g    (vector-ref sess 2))
         (tenc (vector-ref sess 14))
         (s32  (cond
                 ((s32vector? tok-seq) tok-seq)
                 ((list? tok-seq)
                  (let* ((len (length tok-seq)) (v (make-s32vector len 0)))
                    (let lp ((xs tok-seq) (i 0))
                      (when (< i len) (s32vector-set! v i (car xs)) (lp (cdr xs) (+ i 1))))
                    v))
                 (else '#s32())))
         (n    (s32vector-length s32)))
    (if (<= n 0)
      0
      (let* ((chunk-cfg (*prefill-chunk-size*))
             (chunk-sz  (max 1 (min 2048 (if (> chunk-cfg 0) chunk-cfg 1))))
             (chunks    (plan-optimal-prefill-chunks n chunk-sz))
             (piece-fn  (and (vector-ref sess 3) (%make-raw-piece-decoder (vector-ref sess 3) (vector-ref sess 6))))
             (tot-pf    (or total-pf-opt (+ (gpu-prog-pos g) n)))
             (pos0      (gpu-prog-pos g))
             (rc        (oopp-run-prefill-chunks-async! g tenc s32 0 chunks tot-pf piece-fn)))
        (cond
          ((= rc +oopp-prefill-rc-timeout+)
           +oopp-prefill-rc-timeout+)
          ((not (= rc 0))
           (error "model-session-prefill-delta!: GPU wave failed"
                  rc pos0 (gpu-prog-pos g) n (gpu-prog-max-seq g) chunk-sz (gpu-prog-oopp-compacted? g)))
          (else
           (vector-set! sess 8 #t)
           (vector-set! sess 9 #f)
           n))))))

;; Pure Lean-bound OOPP-aligned bounded-tail MTP prefill sync window (`mtp_prefill_oopp_compacted_window_sound`):
;; when `oopp-compacted? = #t`, `main-b-h4` holds strictly `[0 .. b-final - 1]` compacted Layer-N rows;
;; bounds sync to trailing `<= 32` contiguous tail rows ending at `b-final - 1` (80x faster TTFT, 0 stale reads!).
(def +mtp-oopp-max-sync-cap+ 32)
(def +mtp-batched-prefill-sync-cap+ 256)

;; Pure Lean-bound effective MTP prompt KV sync cap (`mtpEffectiveSyncCap`):
;; uncompacted prompts sync up to 256 tokens in <=4 batched CBs (`0` KV holes on ChatML!),
;; while compacted OOPP windows preserve the strict `<= 32` tail safety bound.
(def (mtp-effective-sync-cap (oopp-compacted? : :boolean)) => :fixnum
  (if oopp-compacted? +mtp-oopp-max-sync-cap+ +mtp-batched-prefill-sync-cap+))

(def (mtp-oopp-final-lslot (oopp-compacted? : :boolean) (last-cb : :fixnum) (b-final : :fixnum)) => :fixnum
  (let ((eff (if (and oopp-compacted? (fx> b-final 0) (fx<= b-final last-cb)) b-final last-cb)))
    (if (fx> eff 0) (fx- eff 1) 0)))

(def (mtp-oopp-sync-len (oopp-compacted? : :boolean) (mc : :fixnum)
                        (last-cb : :fixnum) (b-final : :fixnum) (max-cap : :fixnum := +mtp-oopp-max-sync-cap+)) => :fixnum
  (let ((lslot (mtp-oopp-final-lslot oopp-compacted? last-cb b-final)))
    (fxmax 0 (fxmin max-cap (fxmin mc lslot)))))

(def (mtp-oopp-src-off (oopp-compacted? : :boolean) (mc : :fixnum)
                       (last-cb : :fixnum) (b-final : :fixnum) (max-cap : :fixnum := +mtp-oopp-max-sync-cap+)) => :fixnum
  (fxmax 0 (fx- (mtp-oopp-final-lslot oopp-compacted? last-cb b-final)
                (mtp-oopp-sync-len oopp-compacted? mc last-cb b-final max-cap))))

(def (model-session-continue-encoded-with-anchor! sess pids start-pos anchor-len (snap-hook #f))
  (let* ((g       (vector-ref sess 2))
         (max-seq (gpu-prog-max-seq g))
         (cap     (max 64 (- max-seq 64)))
         (raw-n   (if (list? pids) (length pids) 0)))
    (if (<= raw-n 0)
      (values -3 0)
      (let* ((over? (> raw-n cap))
             (eff-pids (if (not over?)
                         pids
                         ;; Preserve Stratum-0 prefix (first 64 toks) + most recent focal tail within `cap`
                         (let* ((head-k (min 64 (quotient cap 4)))
                                (tail-k (- cap head-k))
                                (drop-k (- raw-n tail-k)))
                           (append
                             (let lp ((xs pids) (k head-k) (acc '()))
                               (if (or (<= k 0) (null? xs)) (reverse acc) (lp (cdr xs) (- k 1) (cons (car xs) acc))))
                             (let dr ((xs pids) (d drop-k))
                               (if (or (<= d 0) (null? xs)) xs (dr (cdr xs) (- d 1))))))))
             (n   (length eff-pids))
             (st  (if (and (not over?) (> start-pos 0) (< start-pos n) (= (gpu-prog-pos g) start-pos))
                    start-pos 0))
             (anc (max st (min (- n 1) (if over? (- n 1) anchor-len))))
             (tot (- n 1))
             (take-range
               (lambda (xs lo hi)
                 (let drop ((cur xs) (i 0))
                   (if (or (>= i lo) (null? cur))
                     (let tk ((c cur) (k (- hi lo)) (acc '()))
                       (if (or (<= k 0) (null? c)) (reverse acc) (tk (cdr c) (- k 1) (cons (car c) acc))))
                     (drop (cdr cur) (+ i 1)))))))
        (when (= st 0)
          (model-session-reset! sess)
          (let ((mtp (and (> (vector-length sess) 13) (vector-ref sess 13))))
            (when mtp ((vector-ref mtp 2) eff-pids))))
        (let* ((mtp    (and (> (vector-length sess) 13) (vector-ref sess 13)))
               (mtp-pf (and mtp (> (vector-length mtp) 5) (vector-ref mtp 5)))
               (sync-mtp-segment!
                 (lambda (seg-start seg-end)
                   (when (and mtp-pf (> seg-end seg-start))
                     (let* ((seg-len (- seg-end seg-start))
                            (csz     (max 1 (min 2048 (if (> (*prefill-chunk-size*) 0) (*prefill-chunk-size*) 1))))
                            (chunks  (plan-optimal-prefill-chunks seg-len csz))
                            (last-cb (let lp ((xs chunks) (v seg-len)) (if (null? xs) v (lp (cdr xs) (car xs)))))
                            (c0      (- seg-end last-cb))
                            (mc      (min last-cb (max 0 (- (- n 2) c0))))
                            (comp?   (and (gpu-prog-oopp-compacted? g) #t))
                            (b-fin   (if comp?
                                       (let* ((lkv (gpu-prog-layer-emuu-kv-pos g))
                                              (nl  (if (u32vector? lkv) (u32vector-length lkv) 0))
                                              (lv  (if (fx> nl 0) (u32vector-ref lkv (fx- nl 1)) 0)))
                                         (if (and (fx> lv 0) (fx<= lv last-cb)) lv last-cb))
                                       last-cb))
                            (ecap    (mtp-effective-sync-cap comp?))
                            (lslot   (mtp-oopp-final-lslot comp? last-cb b-fin))
                            (slen    (mtp-oopp-sync-len comp? mc last-cb b-fin ecap))
                            (soff    (mtp-oopp-src-off comp? mc last-cb b-fin ecap))
                            (sc0     (max 0 (- (- seg-end 1) slen))))
                       (if (> slen 0)
                         (let ((min2 (make-s32vector slen 0))
                               (tail (take-range eff-pids (+ sc0 1) (+ sc0 1 slen))))
                           (let lp ((xs tail) (j 0)) (when (and (pair? xs) (< j slen)) (s32vector-set! min2 j (car xs)) (lp (cdr xs) (+ j 1))))
                           (mtp-pf min2 slen sc0 lslot soff))
                         (mtp-pf '#s32() 0 sc0 lslot soff))))))
               (rc1 (if (> anc st)
                      (model-session-prefill-delta! sess (take-range eff-pids st anc) tot)
                      0)))
          (if (= rc1 +oopp-prefill-rc-timeout+)
            (begin
              (model-session-reset! sess)
              (values +oopp-prefill-rc-timeout+ 0))
            (begin
              ;; Two-segment anchored prefill zero-hole MTP KV grounding
              ;; (`FrechetCoupledSurvivalAndMtpLiveUnlockSafety.lean` Theorem 13):
              ;; ground `[st..anc)` into MTP KV BEFORE `[anc..tot)` overwrites hidden states!
              (when (and (> anc st) (> tot anc))
                (sync-mtp-segment! st anc))
              (when (and snap-hook (not over?) (= (gpu-prog-pos g) anc))
                (snap-hook))
              (let ((rc2 (if (> tot anc)
                           (model-session-prefill-delta! sess (take-range eff-pids anc tot) tot)
                           0)))
                (if (= rc2 +oopp-prefill-rc-timeout+)
                  (begin
                    (model-session-reset! sess)
                    (values +oopp-prefill-rc-timeout+ 0))
                  (begin
                    ;; Sync native MTP head KV & last-slot from the final prefill segment (`[anc..tot)` or `[st..anc)`).
                    (if (> tot anc)
                      (sync-mtp-segment! anc tot)
                      (sync-mtp-segment! st anc))
                    (vector-set! sess 12 eff-pids)
                    (vector-set! sess 7 (list-ref eff-pids (- n 1)))
                    (vector-set! sess 8 #t)
                    (vector-set! sess 9 #f)
                    (u32vector-set! (vector-ref sess 11) 0 0)
                    (values n st)))))))))))

(def (model-session-continue-encoded-from-lcp! sess pids lcp)
  (let ((n (if (list? pids) (length pids) 0)))
    (model-session-continue-encoded-with-anchor! sess pids lcp (max 0 (- n 1)) #f)))

(def (model-session-begin-chat-with-encoded-prefix! sess prefix-toks pids)
  (let* ((n     (if (list? pids) (length pids) 0))
         (clen  (if (list? prefix-toks) (length prefix-toks) 0))
         (match?
          (and (> clen 0) (< clen n)
               (let lp ((a prefix-toks) (b pids))
                 (cond ((null? a) #t) ((null? b) #f)
                       ((= (car a) (car b)) (lp (cdr a) (cdr b)))
                       (else #f))))))
    (model-session-continue-encoded-with-anchor!
      sess pids (if match? clen 0) (max 0 (- n 1)) #f)))

(def (model-session-begin-chat-with-prefix! sess prefix-toks turns-wire (enable-thinking? #t))
  (let ((pids (model-session-encode-chat-tokens sess turns-wire enable-thinking?)))
    (model-session-begin-chat-with-encoded-prefix! sess prefix-toks pids)))

(def (model-session-inject-tokens! sess forced-toks)
  (mtl-graph-session-inject-tokens! sess forced-toks))

(def (model-session-attach-gdn-pool! sess (slot-cap 4))
  (mtl-graph-session-attach-gdn-pool! sess slot-cap))

(def (model-session-gdn-pool sess)
  (mtl-graph-session-gdn-pool sess))

(def (model-session-snapshot-slot! sess (parent-id -1) (epoch 1))
  (mtl-graph-session-snapshot-slot! sess parent-id epoch))

(def (model-session-rewind-slot-with-role-update!
       sess slot-id unified-floor update-text (open-think-after? #f))
  (mtl-graph-session-rewind-slot-with-role-update!
    sess mg-tok-encode-list slot-id unified-floor update-text open-think-after?))

(def (model-session-next-piece! sess temperature rng-seed out-u8 out-u32-4)
  (cond
   ((not (vector-ref sess 8)) -1)
   ((vector-ref sess 9)
    (u32vector-set! out-u32-4 0 0) (u32vector-set! out-u32-4 1 1)
    (u32vector-set! out-u32-4 2 0) (u32vector-set! out-u32-4 3 0) 0)
   (else
    (let* ((g (vector-ref sess 2)) (tok (vector-ref sess 3)) (eos-ids (vector-ref sess 5))
           (clean (vector-ref sess 6)) (in-tok (vector-ref sess 7))
           (pend (vector-ref sess 10)) (plen (vector-ref sess 11)) (tenc (vector-ref sess 14))
           (sc  (and (> (vector-length sess) 16) (vector-ref sess 16)))
           (st4 (if sc (vector-ref sc 0) (make-u32vector 4 0)))
           (rc  (gpu-prog-run-step! g tenc in-tok (exact->inexact temperature) rng-seed st4 #f
                                    (and sc (vector-ref sc 1)) (and sc (vector-ref sc 2)) (and sc (vector-ref sc 3)))))
      (if (not (= rc 0)) -2
        (let* ((next-tok (u32vector-ref st4 0)) (nan-inf (u32vector-ref st4 1))
               (step-us (u32vector-ref st4 2)) (is-eos? (not (not (memv next-tok eos-ids)))))
          (vector-set! sess 7 next-tok) (when is-eos? (vector-set! sess 9 #t))
          (u32vector-set! out-u32-4 0 next-tok) (u32vector-set! out-u32-4 1 (if is-eos? 1 0))
          (u32vector-set! out-u32-4 2 nan-inf) (u32vector-set! out-u32-4 3 step-us)
          (if is-eos?
            (%mg-utf8-flush! pend plen (make-u8vector 0) 0 1 out-u8)
            (let* ((raw-buf (if sc (vector-ref sc 4) (make-u8vector 256 0)))
                   (raw-len (tok-decode-piece-into-u8! tok next-tok raw-buf)))
              (let-values (((c-buf c-len) (if clean (clean raw-buf raw-len) (values raw-buf raw-len))))
                (%mg-utf8-flush! pend plen c-buf c-len 0 out-u8))))))))))

;; Dock authentic Tier-1 `:clan/poo/mop` `DecisionHeadModelSessionCap.` downward
;; into `Std.Contracts` so `reasoning/decision-head` stays strictly closed below
;; both `models/mtl-graph` and `runtime/`.
(register-decision-head-model-session-capability!
  (make-decision-head-model-session-capability
    'mtl-graph-model-session
    mg-tok-encode-list
    model-session-encode-chat-tokens
    model-session-begin-chat-ex!
    model-session-begin-chat-with-prefix!
    model-session-forward-hidden!
    model-session-read-hidden-f32!
    model-session-blit-hidden-to-buf-async!
    model-session-hidden-size
    model-session-gdn-pool
    model-session-reset!))
