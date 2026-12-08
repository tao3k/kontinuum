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

(import (only-in :clan/poo/object .call)
        :tao3k/kontinuum/csrc/ffi-gpu-device
        (only-in :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime
                 c-kont-tok-load
                 c-kont-tok-destroy
                 c-kont-tok-encode-into-s32
                 c-kont-tok-decode-piece-into-u8)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/graph-pipeline-objects
                 active-graph-pipeline-profile)
        :tao3k/kontinuum/runtime/decode/device-program
        :tao3k/kontinuum/runtime/decode/gdn-lineage-pool
        :tao3k/kontinuum/runtime/decode/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/decode/metal-wave-actuator
        :tao3k/kontinuum/runtime/emmu-kv/shortlist)

(export
  ;; Constants matching `kont_mg_op_kind_t`
  +mg-none-buf+
  +mg-none-w+
  +mg-op-embed+
  +mg-op-rmsnorm+
  +mg-op-rmsnorm-add+
  +mg-op-merge-norm-scale+
  +mg-op-linear+
  +mg-op-glu-linear+
  +mg-op-qkv-prep+
  +mg-op-gqa-attn+
  +mg-op-router-topk+
  +mg-op-moe-gu+
  +mg-op-moe-down-acc+
  +mg-op-shexp-down-add+
  +mg-op-hc-group-rmsnorm+
  +mg-op-hc-down-inject+
  +mg-op-hc-up-mix+
  +mg-op-hc-post-inject+
  +mg-op-ple-gate-conv+
  +mg-op-gdn-conv-silu+
  +mg-op-gdn-l2norm-qk+
  +mg-op-gdn-recurrence+
  +mg-op-lm-head-argmax+
  +mg-op-residual-add+
  +mg-op-broadcast-concat+
  ;; Store metadata & tensor discovery helpers
  mg-meta-str
  mg-meta-u32
  mg-meta-f32
  mg-meta-u64-vec
  mg-has-tensor?
  mg-tensor-info
  ;; Graph builder primitives
  mg-alloc-scratch!
  mg-alloc-state!
  mg-alloc-kv!
  mg-bind-w!
  mg-bind-w-opt!
  mg-bind-ple!
  mg-emit!
  mg-set-output!
  mg-copy-buf!
  mg-register-graph-mtp!
  ;; Tokenizer & wire-turn helpers for Scheme model modules
  mg-tok-encode-list
  mg-parse-turns-wire
  mg-clean-spm-bytes
  ;; Architecture Registry & Session Lifecycle
  register-model-arch!
  registered-model-arches
  open-model-session
  model-session-close!
  model-session-reset!
  model-session-vocab-size
  model-session-op-count
  model-session-arch
  model-session-graph
  model-session-eos-ids
  model-session-mtp-draft-fn
  model-session-mtp-advance!
  model-session-ranked-shortlist-core
  model-session-next-input-tok
  model-session-last-prompt-ids
  model-session-decode-token->utf8!
  model-session-hidden-size
  model-session-read-hidden-f32!
  model-session-encode-chat-tokens
  model-session-forward-hidden!
  model-session-copy-hidden-to-buf!
  model-session-blit-hidden-to-buf-async!
  current-enable-thinking?
  model-session-begin-chat!
  model-session-begin-chat-ex!
  model-session-begin-chat-with-prefix!
  model-session-inject-tokens!
  model-session-attach-gdn-pool!
  model-session-gdn-pool
  model-session-snapshot-slot!
  model-session-rewind-slot-with-role-update!
  model-session-next-piece!)

(def current-enable-thinking? (make-parameter #t))
(def +session-gdn-pools+ (make-hash-table-eq))

(def (mg-meta-str store key (default-val ""))
  (let* ((buf (make-u8vector 512 0))
         (n   (c-kont-gguf-store-meta-str store key buf)))
    (if (< n 0)
      default-val
      (utf8->string (subu8vector buf 0 (min n 511))))))

(def (mg-meta-u32 store key default-val)
  (c-kont-gguf-store-meta-u32 store key default-val))

(def (mg-meta-f32 store key default-val)
  (c-kont-gguf-store-meta-f32 store key (exact->inexact default-val)))

(def (mg-meta-u64-vec store key (max-n 64))
  (let* ((v (make-u64vector max-n 0))
         (n (c-kont-gguf-store-meta-u64-arr store key v)))
    (if (<= n 0) (make-u64vector 0) (subu64vector v 0 n))))

(def (mg-has-tensor? store name)
  (= 1 (c-kont-gguf-store-has-tensor store name)))

(def (mg-tensor-info store name)
  ;; Returns #(ggml_type ne0 ne1 ne2 n_elems) or #f.
  (let ((v (make-u64vector 5 0)))
    (if (= 1 (c-kont-gguf-store-tensor-info store name v)) v #f)))

(def (mg-alloc-scratch! g n-bytes) (gpu-prog-alloc-buf! g n-bytes 0))
(def (mg-alloc-state! g n-bytes)   (gpu-prog-alloc-buf! g n-bytes 1))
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
;; Pure-Scheme streaming UTF-8 multi-byte prefix buffer flush (ADR-0188 Wave-9). Buffers incomplete trailing 2..4 byte
;; UTF-8 sequences in `pend`/`plen[0]` across BPE/SentencePiece CJK tokens.
(def (%mg-utf8-flush! (pend : :u8vector) (plen : :u32vector)
                      (raw : :u8vector) (rlen : :fixnum)
                      (is-eos : :fixnum) (out : :u8vector)) => :fixnum
  (let* ((pl   (fxmin 7 (u32vector-ref plen 0)))
         (tot  (fx+ pl rlen))
         (cap  (u8vector-length out))
         (tmp  (make-u8vector tot 0)))
    (let c1 ((i 0)) (when (fx< i pl) (u8vector-set! tmp i (u8vector-ref pend i)) (c1 (fx+ i 1))))
    (let c2 ((i 0)) (when (fx< i rlen) (u8vector-set! tmp (fx+ pl i) (u8vector-ref raw i)) (c2 (fx+ i 1))))
    (let* ((tail-incomplete
             (if (or (not (fx= is-eos 0)) (fx= tot 0))
               0
               (let lp ((k 1))
                 (if (or (fx> k 3) (fx> k tot))
                   0
                   (let ((b (u8vector-ref tmp (fx- tot k))))
                     (cond
                      ((fx< b #x80) 0)
                      ((fx= (fxand b #xC0) #x80) (lp (fx+ k 1)))
                      ((fx= (fxand b #xE0) #xC0) (if (fx< k 2) k 0))
                      ((fx= (fxand b #xF0) #xE0) (if (fx< k 3) k 0))
                      ((fx= (fxand b #xF8) #xF0) (if (fx< k 4) k 0))
                      (else 0)))))))
           (emit (fxmin cap (fx- tot tail-incomplete))))
      (let ce ((i 0)) (when (fx< i emit) (u8vector-set! out i (u8vector-ref tmp i)) (ce (fx+ i 1))))
      (let cp ((i 0))
        (when (fx< i tail-incomplete)
          (u8vector-set! pend i (u8vector-ref tmp (fx+ (fx- tot tail-incomplete) i)))
          (cp (fx+ i 1))))
      (u32vector-set! plen 0 tail-incomplete)
      emit)))

(def (mg-tok-encode-list tok text)
  (if (or (not (string? text)) (= (string-length text) 0))
    '()
    (let* ((cap (max 64 (+ (* 4 (string-length text)) 32)))
           (buf (make-s32vector cap 0))
           (n   (c-kont-tok-encode-into-s32 tok text buf cap)))
      (if (<= n 0)
        '()
        (let lp ((i 0) (acc '()))
          (if (>= i n) (reverse acc)
            (lp (+ i 1) (cons (s32vector-ref buf i) acc))))))))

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

(def (%hex-digit b)
  (cond
   ((and (>= b 48) (<= b 57)) (- b 48))
   ((and (>= b 65) (<= b 70)) (+ 10 (- b 65)))
   ((and (>= b 97) (<= b 102)) (+ 10 (- b 97)))
   (else -1)))

(def (mg-clean-spm-bytes raw-u8 raw-len)
  ;; Decodes SentencePiece `<0xNN>` byte fallback and maps U+2581 (\xE2\x96\x81) -> ASCII space.
  (if (and (= raw-len 6)
           (= (u8vector-ref raw-u8 0) 60)  ;; '<'
           (= (u8vector-ref raw-u8 1) 48)  ;; '0'
           (= (u8vector-ref raw-u8 2) 120) ;; 'x'
           (= (u8vector-ref raw-u8 5) 62)) ;; '>'
    (let ((hi (%hex-digit (u8vector-ref raw-u8 3)))
          (lo (%hex-digit (u8vector-ref raw-u8 4))))
      (if (and (>= hi 0) (>= lo 0))
        (let ((v (make-u8vector 1 (+ (* hi 16) lo)))) (values v 1))
        (values raw-u8 raw-len)))
    (let ((out (make-u8vector raw-len 0)))
      (let lp ((i 0) (o 0))
        (cond
         ((>= i raw-len) (values out o))
         ((and (<= (+ i 3) raw-len)
               (= (u8vector-ref raw-u8 i) #xE2)
               (= (u8vector-ref raw-u8 (+ i 1)) #x96)
               (= (u8vector-ref raw-u8 (+ i 2)) #x81))
          (u8vector-set! out o 32)
          (lp (+ i 3) (+ o 1)))
         (else
          (u8vector-set! out o (u8vector-ref raw-u8 i))
          (lp (+ i 1) (+ o 1))))))))

;; -------------------------------------------------------------------------
;; Model Architecture Registry & Runtime Session
;; -------------------------------------------------------------------------
(def +model-arch-registry+ (make-hash-table))

(def (register-model-arch! arch-name builder-fn)
  (hash-put! +model-arch-registry+ arch-name builder-fn))

(def (registered-model-arches)
  (hash-keys +model-arch-registry+))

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
(def +graph-mtp-hooks+ (make-hash-table-eq))

(def (mg-copy-buf! src-g src-buf src-off dst-g dst-buf dst-off n-bytes)
  (gpu-prog-copy-buf! src-g src-buf src-off dst-g dst-buf dst-off n-bytes))

;; Register optional native MTP hooks
;; `(vector draft-fn advance-fn reset-fn close-fn [seed-tok-fn] [prefill-chunk-fn])` for `g`.
(def (mg-register-graph-mtp! g draft-fn advance-fn reset-fn close-fn
                             (seed-tok-fn #f) (prefill-chunk-fn #f))
  (hash-put! +graph-mtp-hooks+ g
             (vector draft-fn advance-fn reset-fn close-fn seed-tok-fn prefill-chunk-fn)))

(def (%make-raw-piece-decoder tok clean-bytes-fn)
  (let ((raw-tmp (make-u8vector 256 0)))
    (lambda (tid out-u8)
      (let ((rlen (c-kont-tok-decode-piece-into-u8 tok tid raw-tmp)))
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

(def (open-model-session gguf-path (max-seq-len 2048) (tok-gguf-path #f))
  (let ((store (c-kont-gguf-store-open gguf-path)))
    (unless store (error "open-model-session: kont_gguf_store_open failed" gguf-path))
    (let* ((arch    (mg-meta-str store "general.architecture" ""))
           (builder (hash-get +model-arch-registry+ arch)))
      (unless builder
        (c-kont-gguf-store-close store)
        (error "open-model-session: unregistered GGUF general.architecture" arch (registered-model-arches)))
      (let ((tok (c-kont-tok-load (or tok-gguf-path gguf-path)))
            (g   (gpu-prog-create store max-seq-len)))
        (unless (and tok g)
          (when tok (c-kont-tok-destroy tok))
          (when g (gpu-prog-close! g))
          (c-kont-gguf-store-close store)
          (error "open-model-session: failed to create tokenizer or device program" gguf-path arch))
        (.call (active-graph-pipeline-profile) .stage-libraries! g)
        (let-values (((encode-turns-fn eos-ids clean-bytes-fn) (builder store g max-seq-len)))
          (gpu-prog-reset! g)
          (let ((mtp (hash-get +graph-mtp-hooks+ g))
                (tenc (make-metal-tape-encoder g DispatchPolicy.)))
            (when mtp
              (hash-remove! +graph-mtp-hooks+ g)
              (when (and (> (vector-length mtp) 4) (vector-ref mtp 4))
                ((vector-ref mtp 4) (%make-raw-piece-decoder tok clean-bytes-fn))))
            ;; slots 14..15: cached tape-encoder for chunked prefill, lazy ranked-core box
            (vector arch store g tok encode-turns-fn eos-ids clean-bytes-fn
                    0 #f #f (make-u8vector 8 0) (make-u32vector 1 0) '() mtp
                    tenc (box #f))))))))

(def (model-session-close! sess)
  (when (vector? sess)
    (let ((pool (hash-get +session-gdn-pools+ sess)))
      (when pool
        (gdn-pool-drain-tickets! pool)
        (hash-remove! +session-gdn-pools+ sess)))
    (let ((mtp (and (> (vector-length sess) 13) (vector-ref sess 13))))
      (when mtp
        ((vector-ref mtp 3))
        (vector-set! sess 13 #f)))
    (when (vector-ref sess 3) (c-kont-tok-destroy (vector-ref sess 3)) (vector-set! sess 3 #f))
    (when (vector-ref sess 2) (gpu-prog-close! (vector-ref sess 2)) (vector-set! sess 2 #f))
    (when (vector-ref sess 1) (c-kont-gguf-store-close (vector-ref sess 1)) (vector-set! sess 1 #f))))

(def (model-session-reset! sess)
  (let ((pool (hash-get +session-gdn-pools+ sess)))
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

(def (model-session-ranked-shortlist-core sess (cap 8192))
  (let ((b (and (> (vector-length sess) 15) (vector-ref sess 15))))
    (or (and b (unbox b))
        (let* ((vocab (model-session-vocab-size sess))
               (core  (emmu-shortlist-build-ranked-core
                        vocab (min vocab cap)
                        (%make-raw-piece-decoder (vector-ref sess 3) (vector-ref sess 6))
                        0.58 0.28 (model-session-eos-ids sess))))
          (when b (set-box! b core))
          core))))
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
             (raw-len (c-kont-tok-decode-piece-into-u8 tok tok-id raw-buf)))
        (let-values (((c-buf c-len) (if clean (clean raw-buf raw-len) (values raw-buf raw-len))))
          (%mg-utf8-flush! pend plen c-buf c-len 0 out-u8))))))

(def (model-session-begin-chat! sess turns-wire)
  (model-session-reset! sess)
  (let* ((g        (vector-ref sess 2))
         (tok      (vector-ref sess 3))
         (enc-fn   (vector-ref sess 4))
         (max-seq  (gpu-prog-max-seq g))
         (cap      (max 64 (- max-seq 64)))
         (turns    (mg-parse-turns-wire turns-wire))
         (ids-list (enc-fn tok turns))
         (n        (min cap (length ids-list))))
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
               (chunk-env (or (string->number (getenv "KONT_CHUNK_PREFILL" "8")) 8))
               (chunk-sz  (max 1 (min 8 (if (> chunk-env 0) chunk-env 1))))
               (n-pf (- n 1)))
          (vector-set! sess 12 pids)
          ;; Reset MTP & seed EMMU-KV lineage shortlist BEFORE warming its Prompt KV!
          (when mtp ((vector-ref mtp 2) pids))
          (let ((rc (if (<= n-pf 0)
                      0
                      ;; 100% pure-Scheme batched chunked prefill (`B <= 8` zero-spill mv4-2d)
                      (let* ((nops (gpu-prog-op-count g))
                             (cin  (make-s32vector chunk-sz 0))
                             (min2 (make-s32vector chunk-sz 0))
                             (cout (make-s32vector chunk-sz -1))
                             (st4  (make-u32vector 4 0)))
                        (let lp ((c0 0))
                          (if (>= c0 n-pf)
                            0
                            (let* ((cb (min chunk-sz (- n-pf c0)))
                                   (last-chunk? (= (+ c0 cb) n-pf)))
                              (do ((j 0 (+ j 1))) ((= j cb))
                                (s32vector-set! cin j (s32vector-ref s32 (+ c0 j))))
                              (let* ((r0 (gpu-prog-begin-wave! g cin cb 0 #f))
                                     (tk (if (= r0 0) (graph-tape-submit-range! tenc 0 nops cb c0 0 0) -1))
                                     (r1 (if (>= tk 0) (gpu-prog-wait-ticket! g tk) -1))
                                     (r2 (if (= r1 0) (gpu-prog-end-wave! g cb 0 1 cout st4) -1)))
                                (if (not (= r2 0))
                                  -4
                                  (begin
                                    (when mtp-pf
                                      (let ((mc (min cb (max 0 (- (- n 2) c0)))))
                                        (when (> mc 0)
                                          (do ((j 0 (+ j 1))) ((= j mc))
                                            (s32vector-set! min2 j (s32vector-ref s32 (+ c0 j 1)))))
                                        (mtp-pf min2 mc c0 (if last-chunk? (- cb 1) -1))))
                                    (lp (+ c0 cb))))))))))))
            (if (= rc 0)
              (begin
                (vector-set! sess 7 (s32vector-ref s32 (- n 1)))
                (vector-set! sess 8 #t)
                (vector-set! sess 9 #f)
                n)
              -4)))))))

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

;; M22: Pure backbone forward pass (`run-lmhead = 0`) over `tok-ids` (list or s32vector)
;; starting at the current `gpu-prog-pos` WITHOUT running `+mg-op-lm-head-argmax+` and
;; WITHOUT injecting any discarded sampled token. Leaves the exact post-RMSNorm hidden
;; state of the final token in `b-h[last-row]` and returns `(values hbuf last-row hdim)`.
(def (model-session-forward-hidden! sess tok-ids (chunk-sz 8))
  (let* ((g     (vector-ref sess 2))
         (tenc  (vector-ref sess 14))
         (nops  (gpu-prog-op-count g))
         (s32   (cond
                  ((s32vector? tok-ids) tok-ids)
                  ((list? tok-ids)
                   (let* ((len (length tok-ids))
                          (v   (make-s32vector len 0)))
                     (let lp ((xs tok-ids) (i 0))
                       (when (< i len)
                         (s32vector-set! v i (car xs))
                         (lp (cdr xs) (+ i 1))))
                     v))
                  (else (error "model-session-forward-hidden!: expected list or s32vector" tok-ids))))
         (n     (s32vector-length s32)))
    (if (<= n 0)
      (values -1 0 0)
      (let* ((chunk (max 1 (min 32 chunk-sz)))
             (cin   (make-s32vector chunk 0))
             (cout  (make-s32vector chunk -1))
             (st4   (make-u32vector 4 0))
             (last-cb 1))
        (let lp ((c0 0))
          (when (< c0 n)
            (let ((cb   (min chunk (- n c0)))
                  (pos0 (gpu-prog-pos g)))
              (set! last-cb cb)
              (do ((j 0 (+ j 1))) ((= j cb))
                (s32vector-set! cin j (s32vector-ref s32 (+ c0 j))))
              (let* ((r0 (gpu-prog-begin-wave! g cin cb 0 #f))
                     (tk (if (= r0 0) (graph-tape-submit-range! tenc 0 nops cb pos0 0 0) -1))
                     (r1 (if (>= tk 0) (gpu-prog-wait-ticket! g tk) -1))
                     (r2 (if (= r1 0) (gpu-prog-end-wave! g cb 0 1 cout st4) -1)))
                (unless (= r2 0)
                  (error "model-session-forward-hidden!: GPU wave failed" r0 tk r1 r2)))
              (lp (+ c0 cb)))))
        (vector-set! sess 8 #t)
        (vector-set! sess 9 #f)
        (let-values (((hbuf hdim) (%session-lmhead-hidden-info sess)))
          (values hbuf (- last-cb 1) hdim))))))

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

;; M29: Zero-reset chat continuation from an already-restored M15 prefix anchor.
;; Assumes the caller restored `prefix-toks` into live GPU state (`gpu-prog-pos == clen`).
;; If the encoded chat prompt starts with `prefix-toks`, forwards ONLY the remaining
;; suffix tokens `prompt-toks[clen..n-2]` without calling `model-session-reset!` and
;; primes `sess[7] = last-tok`. Returns `(values total-prompt-toks saved-toks)`.
(def (model-session-begin-chat-with-prefix! sess prefix-toks turns-wire (enable-thinking? #t))
  (let* ((g     (vector-ref sess 2))
         (pids  (model-session-encode-chat-tokens sess turns-wire enable-thinking?))
         (n     (length pids))
         (clen  (if (list? prefix-toks) (length prefix-toks) 0))
         (match?
          (and (> clen 0) (< clen n) (= (gpu-prog-pos g) clen)
               (let lp ((a prefix-toks) (b pids))
                 (cond ((null? a) #t)
                       ((null? b) #f)
                       ((= (car a) (car b)) (lp (cdr a) (cdr b)))
                       (else #f))))))
    (if (not match?)
      (let ((tot (model-session-begin-chat-ex! sess turns-wire enable-thinking?)))
        (values tot 0))
      (let* ((suffix (let drop ((xs pids) (k clen))
                       (if (<= k 0) xs (drop (cdr xs) (- k 1)))))
             (slen   (length suffix))
             (pf-cnt (- slen 1)))
        (vector-set! sess 12 pids)
        (when (> pf-cnt 0)
          (let ((pf-toks (let take ((xs suffix) (k pf-cnt) (acc '()))
                           (if (<= k 0) (reverse acc) (take (cdr xs) (- k 1) (cons (car xs) acc))))))
            (model-session-forward-hidden! sess pf-toks)))
        (vector-set! sess 7 (list-ref suffix (- slen 1)))
        (vector-set! sess 8 #t)
        (vector-set! sess 9 #f)
        (u32vector-set! (vector-ref sess 11) 0 0)
        (values n clen)))))

;; Append forced tokens (e.g., clean `</think>\n\n` or ChatML role-boundary delta)
;; directly into live Metal KV+GDN state WITHOUT resetting prefix memory!
(def (model-session-inject-tokens! sess forced-toks)
  (if (or (null? forced-toks) (not (vector-ref sess 8)))
    0
    (let* ((g     (vector-ref sess 2))
           (tenc  (vector-ref sess 14))
           (cur   (vector-ref sess 7))
           (seq   (cons cur forced-toks))
           (n     (length seq))
           (n-pf  (- n 1))
           (nops  (gpu-prog-op-count g))
           (pos0  (gpu-prog-pos g))
           (chunk 8)
           (s32   (make-s32vector n 0)))
      (let lp ((xs seq) (i 0))
        (when (< i n)
          (s32vector-set! s32 i (car xs))
          (lp (cdr xs) (+ i 1))))
      (let ((cin  (make-s32vector chunk 0))
            (cout (make-s32vector chunk -1))
            (st4  (make-u32vector 4 0)))
        (let lp ((c0 0))
          (when (< c0 n-pf)
            (let ((cb (min chunk (- n-pf c0))))
              (do ((j 0 (+ j 1))) ((= j cb))
                (s32vector-set! cin j (s32vector-ref s32 (+ c0 j))))
              (let* ((r0 (gpu-prog-begin-wave! g cin cb 0 #f))
                     (tk (if (= r0 0) (graph-tape-submit-range! tenc 0 nops cb (+ pos0 c0) 0 0) -1))
                     (r1 (if (>= tk 0) (gpu-prog-wait-ticket! g tk) -1))
                     (r2 (if (= r1 0) (gpu-prog-end-wave! g cb 0 1 cout st4) -1)))
                (unless (= r2 0)
                  (error "model-session-inject-tokens!: GPU wave failed" r0 tk r1 r2)))
              (lp (+ c0 cb))))))
      (vector-set! sess 7 (s32vector-ref s32 (- n 1)))
      (vector-set! sess 8 #t)
      (vector-set! sess 9 #f)
      (length forced-toks))))

(def (model-session-attach-gdn-pool! sess (slot-cap 4))
  (let ((pool (make-gdn-lineage-pool (vector-ref sess 2) slot-cap)))
    (hash-put! +session-gdn-pools+ sess pool)
    pool))

(def (model-session-gdn-pool sess)
  (or (hash-get +session-gdn-pools+ sess)
      (model-session-attach-gdn-pool! sess 4)))

(def (model-session-snapshot-slot! sess (parent-id -1) (epoch 1))
  (let ((pool (model-session-gdn-pool sess)))
    (gdn-pool-alloc-and-snapshot! pool parent-id epoch (vector-ref sess 7))))

;; M14 + M15: Atomic multi-slot Metal GDN restore + GQA position rewind +
;; ChatML role-boundary external update injection (`</think><|im_end|>\n<|im_start|>user\n...`).
;; Returns `(values rc injected-toks restored-pos restored-epoch)`.
(def (model-session-rewind-slot-with-role-update!
       sess slot-id unified-floor update-text (open-think-after? #f))
  (let ((pool (model-session-gdn-pool sess))
        (tok  (vector-ref sess 3)))
    (let-values (((rc rpos rep rtok) (gdn-pool-restore-slot! pool slot-id unified-floor)))
      (if (not (= rc 0))
        (values rc 0 rpos rep)
        (begin
          (vector-set! sess 7 rtok)
          (vector-set! sess 8 #t)
          (vector-set! sess 9 #f)
          ;; Enforce M14 ChatML role boundary (qwen35/qwen4 special token IDs)
          (let* ((im-s 248045) (im-e 248046) (th-s 248068) (th-e 248069)
                 (nl   (mg-tok-encode-list tok "\n"))
                 (nl2  (mg-tok-encode-list tok "\n\n"))
                 (role-ids
                  (append
                    (list th-e im-e) nl
                    (list im-s) (mg-tok-encode-list tok "user\n")
                    (mg-tok-encode-list tok update-text)
                    (list im-e) nl
                    (list im-s) (mg-tok-encode-list tok "assistant\n")
                    (list th-s)
                    (if open-think-after?
                      nl
                      (append nl2 (list th-e) nl2))))
                 (ninj (model-session-inject-tokens! sess role-ids)))
            (values 0 ninj rpos rep)))))))

(def (model-session-next-piece! sess temperature rng-seed out-u8 out-u32-4)
  (cond
   ((not (vector-ref sess 8)) -1)
   ((vector-ref sess 9)
    (u32vector-set! out-u32-4 0 0)
    (u32vector-set! out-u32-4 1 1)
    (u32vector-set! out-u32-4 2 0)
    (u32vector-set! out-u32-4 3 0)
    0)
   (else
    (let* ((g       (vector-ref sess 2))
           (tok     (vector-ref sess 3))
           (eos-ids (vector-ref sess 5))
           (clean   (vector-ref sess 6))
           (in-tok  (vector-ref sess 7))
           (pend    (vector-ref sess 10))
           (plen    (vector-ref sess 11))
           (tenc    (vector-ref sess 14))
           (st4     (make-u32vector 4 0))
           (rc      (gpu-prog-run-step! g tenc in-tok (exact->inexact temperature) rng-seed st4)))
      (if (not (= rc 0))
        -2
        (let* ((next-tok (u32vector-ref st4 0))
               (nan-inf  (u32vector-ref st4 1))
               (step-us  (u32vector-ref st4 2))
               (is-eos?  (not (not (memv next-tok eos-ids)))))
          (vector-set! sess 7 next-tok)
          (when is-eos? (vector-set! sess 9 #t))
          (u32vector-set! out-u32-4 0 next-tok)
          (u32vector-set! out-u32-4 1 (if is-eos? 1 0))
          (u32vector-set! out-u32-4 2 nan-inf)
          (u32vector-set! out-u32-4 3 step-us)
          (if is-eos?
            (%mg-utf8-flush! pend plen (make-u8vector 0) 0 1 out-u8)
            (let* ((raw-buf (make-u8vector 256 0))
                   (raw-len (c-kont-tok-decode-piece-into-u8 tok next-tok raw-buf)))
              (let-values (((c-buf c-len) (if clean (clean raw-buf raw-len) (values raw-buf raw-len))))
                (%mg-utf8-flush! pend plen c-buf c-len 0 out-u8))))))))))
