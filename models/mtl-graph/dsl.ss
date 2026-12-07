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
        :tao3k/kontinuum/csrc/ffi-mtl-graph
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/graph-pipeline-objects
                 active-graph-pipeline-profile)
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
  model-session-begin-chat!
  model-session-next-piece!)

(def +mg-none-buf+             #xFFFFFFFF)
(def +mg-none-w+               -1)
(def +mg-op-embed+             0)
(def +mg-op-rmsnorm+           1)
(def +mg-op-rmsnorm-add+       2)
(def +mg-op-merge-norm-scale+  3)
(def +mg-op-linear+            4)
(def +mg-op-glu-linear+        5)
(def +mg-op-qkv-prep+          6)
(def +mg-op-gqa-attn+          7)
(def +mg-op-router-topk+       8)
(def +mg-op-moe-gu+            9)
(def +mg-op-moe-down-acc+      10)
(def +mg-op-shexp-down-add+    11)
(def +mg-op-hc-group-rmsnorm+  12)
(def +mg-op-hc-down-inject+    13)
(def +mg-op-hc-up-mix+         14)
(def +mg-op-hc-post-inject+    15)
(def +mg-op-ple-gate-conv+     16)
(def +mg-op-gdn-conv-silu+     17)
(def +mg-op-gdn-l2norm-qk+     18)
(def +mg-op-gdn-recurrence+    19)
(def +mg-op-lm-head-argmax+    20)
(def +mg-op-residual-add+      21)
(def +mg-op-broadcast-concat+  22)

(def (mg-meta-str store key (default-val ""))
  (let* ((buf (make-u8vector 512 0))
         (n   (c-kont-mtl-store-meta-str store key buf)))
    (if (< n 0)
      default-val
      (utf8->string (subu8vector buf 0 (min n 511))))))

(def (mg-meta-u32 store key default-val)
  (c-kont-mtl-store-meta-u32 store key default-val))

(def (mg-meta-f32 store key default-val)
  (c-kont-mtl-store-meta-f32 store key (exact->inexact default-val)))

(def (mg-meta-u64-vec store key (max-n 64))
  (let* ((v (make-u64vector max-n 0))
         (n (c-kont-mtl-store-meta-u64-arr store key v)))
    (if (<= n 0) (make-u64vector 0) (subu64vector v 0 n))))

(def (mg-has-tensor? store name)
  (= 1 (c-kont-mtl-store-has-tensor store name)))

(def (mg-tensor-info store name)
  ;; Returns #(ggml_type ne0 ne1 ne2 n_elems) or #f.
  (let ((v (make-u64vector 5 0)))
    (if (= 1 (c-kont-mtl-store-tensor-info store name v)) v #f)))

(def (mg-alloc-scratch! g n-bytes)
  (let ((id (c-kont-mtl-graph-alloc-buf g n-bytes 0)))
    (when (< id 0) (error "mg-alloc-scratch! failed" n-bytes))
    id))

(def (mg-alloc-state! g n-bytes)
  (let ((id (c-kont-mtl-graph-alloc-buf g n-bytes 1)))
    (when (< id 0) (error "mg-alloc-state! failed" n-bytes))
    id))

(def (mg-alloc-kv! g n-bytes)
  (let ((id (c-kont-mtl-graph-alloc-buf g n-bytes 2)))
    (when (< id 0) (error "mg-alloc-kv! failed" n-bytes))
    id))

(def (mg-bind-w! g name)
  (let ((id (c-kont-mtl-graph-bind-weight g name)))
    (when (< id 0) (error "mg-bind-w!: missing GGUF tensor" name))
    id))

(def (mg-bind-w-opt! g name)
  (c-kont-mtl-graph-bind-weight g name))

(def (mg-bind-ple! g name target-buf n-heads head-dim eos-id params-u64)
  (c-kont-mtl-graph-bind-ple g name target-buf n-heads head-dim eos-id
                             params-u64 (u64vector-length params-u64)))

(def (%pack-u32-8 xs default-v)
  (let ((v (make-u32vector 8 default-v)))
    (let lp ((ls xs) (i 0))
      (when (and (pair? ls) (< i 8))
        (u32vector-set! v i (car ls))
        (lp (cdr ls) (+ i 1))))
    v))

(def (%pack-s32-8 xs default-v)
  (let ((v (make-s32vector 8 default-v)))
    (let lp ((ls xs) (i 0))
      (when (and (pair? ls) (< i 8))
        (s32vector-set! v i (car ls))
        (lp (cdr ls) (+ i 1))))
    v))

(def (%pack-f32-4 xs)
  (let ((v (make-f32vector 4 0.0)))
    (let lp ((ls xs) (i 0))
      (when (and (pair? ls) (< i 4))
        (f32vector-set! v i (exact->inexact (car ls)))
        (lp (cdr ls) (+ i 1))))
    v))

(def (mg-emit! g op-kind bufs weights (u-params '()) (f-params '()))
  (let ((rc (c-kont-mtl-graph-append-op
              g op-kind
              (%pack-u32-8 bufs +mg-none-buf+)
              (%pack-s32-8 weights +mg-none-w+)
              (%pack-u32-8 u-params 0)
              (%pack-f32-4 f-params))))
    (unless (= rc 0) (error "mg-emit! failed" op-kind rc))
    rc))

(def (mg-set-output! g logits-buf out-tok-buf out-val-buf vocab-size)
  (c-kont-mtl-graph-set-output g logits-buf out-tok-buf out-val-buf vocab-size))

;; -------------------------------------------------------------------------
;; Tokenizer & Wire Format Utilities (100% Scheme-owned)
;; -------------------------------------------------------------------------
(def (mg-tok-encode-list tok text)
  (if (or (not (string? text)) (= (string-length text) 0))
    '()
    (let* ((cap (max 64 (+ (* 4 (string-length text)) 32)))
           (buf (make-s32vector cap 0))
           (n   (c-kont-mg-tok-encode tok text buf cap)))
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
  (c-kont-mtl-graph-copy-buf src-g src-buf src-off dst-g dst-buf dst-off n-bytes))

;; Register optional native MTP hooks
;; `(vector draft-fn advance-fn reset-fn close-fn [seed-tok-fn] [prefill-chunk-fn])` for `g`.
(def (mg-register-graph-mtp! g draft-fn advance-fn reset-fn close-fn
                             (seed-tok-fn #f) (prefill-chunk-fn #f))
  (hash-put! +graph-mtp-hooks+ g
             (vector draft-fn advance-fn reset-fn close-fn seed-tok-fn prefill-chunk-fn)))

(def (%make-raw-piece-decoder tok clean-bytes-fn)
  (let ((raw-tmp (make-u8vector 256 0)))
    (lambda (tid out-u8)
      (let ((rlen (c-kont-mg-tok-decode-raw tok tid raw-tmp)))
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
  (let ((store (c-kont-mtl-store-open gguf-path)))
    (unless store (error "open-model-session: kont_mtl_store_open failed" gguf-path))
    (let* ((arch    (mg-meta-str store "general.architecture" ""))
           (builder (hash-get +model-arch-registry+ arch)))
      (unless builder
        (c-kont-mtl-store-close store)
        (error "open-model-session: unregistered GGUF general.architecture" arch (registered-model-arches)))
      (let ((tok (c-kont-mg-tok-load (or tok-gguf-path gguf-path)))
            (g   (c-kont-mtl-graph-create store max-seq-len)))
        (unless (and tok g)
          (when tok (c-kont-mg-tok-destroy tok))
          (when g (c-kont-mtl-graph-close g))
          (c-kont-mtl-store-close store)
          (error "open-model-session: failed to create tokenizer or graph" gguf-path arch))
        (.call (active-graph-pipeline-profile) .stage-libraries! g)
        (let-values (((encode-turns-fn eos-ids clean-bytes-fn) (builder store g max-seq-len)))
          (c-kont-mtl-graph-reset g)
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
    (let ((mtp (and (> (vector-length sess) 13) (vector-ref sess 13))))
      (when mtp
        ((vector-ref mtp 3))
        (vector-set! sess 13 #f)))
    (when (vector-ref sess 3) (c-kont-mg-tok-destroy (vector-ref sess 3)) (vector-set! sess 3 #f))
    (when (vector-ref sess 2) (c-kont-mtl-graph-close (vector-ref sess 2)) (vector-set! sess 2 #f))
    (when (vector-ref sess 1) (c-kont-mtl-store-close (vector-ref sess 1)) (vector-set! sess 1 #f))))

(def (model-session-reset! sess)
  (c-kont-mtl-graph-reset (vector-ref sess 2))
  (let ((mtp (and (> (vector-length sess) 13) (vector-ref sess 13))))
    (when mtp ((vector-ref mtp 2))))
  (vector-set! sess 7 0)
  (vector-set! sess 8 #f)
  (vector-set! sess 9 #f)
  (u32vector-set! (vector-ref sess 11) 0 0))

(def (model-session-vocab-size sess)      (c-kont-mtl-graph-vocab-size (vector-ref sess 2)))
(def (model-session-op-count sess)        (c-kont-mtl-graph-op-count (vector-ref sess 2)))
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
      (c-kont-mg-utf8-flush pend plen (make-u8vector 0) 0 1 out-u8)
      (let* ((raw-buf (make-u8vector 256 0))
             (raw-len (c-kont-mg-tok-decode-raw tok tok-id raw-buf)))
        (let-values (((c-buf c-len) (if clean (clean raw-buf raw-len) (values raw-buf raw-len))))
          (c-kont-mg-utf8-flush pend plen c-buf c-len 0 out-u8))))))

(def (model-session-begin-chat! sess turns-wire)
  (model-session-reset! sess)
  (let* ((g        (vector-ref sess 2))
         (tok      (vector-ref sess 3))
         (enc-fn   (vector-ref sess 4))
         (max-seq  (c-kont-mtl-graph-max-seq g))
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
               (chunk-sz  (if (> chunk-env 1) (min 8 chunk-env) 0))
               (n-pf (- n 1)))
          (vector-set! sess 12 pids)
          ;; Reset MTP & seed EMMU-KV lineage shortlist BEFORE warming its Prompt KV!
          (when mtp ((vector-ref mtp 2) pids))
          (let ((rc (cond
                      ((<= n-pf 0) 0)
                      ((and tenc (> chunk-sz 1))
                       ;; Pure-Scheme batched chunked prefill (`B <= 8` zero-spill mv4-2d, 2.5-3.4x faster TTFT!)
                       ;; simultaneously feeds `main-g.b-h4` chunks into `blk.40` MTP Prompt KV!
                       (let* ((nops (c-kont-mtl-graph-op-count g))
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
                               (let* ((r0 (c-kont-mtl-graph-begin-wave g cin cb 0 #f))
                                      (tk (if (= r0 0) (graph-tape-submit-range! tenc 0 nops cb c0 0 0) -1))
                                      (r1 (if (>= tk 0) (c-kont-mtl-graph-wait-ticket g tk) -1))
                                      (r2 (if (= r1 0) (c-kont-mtl-graph-end-wave g cb 0 1 cout st4) -1)))
                                 (if (not (= r2 0))
                                   -4
                                   (begin
                                     ;; Causal alignment: `mtp(p_{t+1}, h4_t)` for `0 <= t <= n-3` (`n-2` pairs),
                                     ;; leaving `mg_pos == n - 2 == main_g_pos - 1` and `last-slot = cb - 1` (`h4_{n-2}`)!
                                     (when mtp-pf
                                       (let ((mc (min cb (max 0 (- (- n 2) c0)))))
                                         (when (> mc 0)
                                           (do ((j 0 (+ j 1))) ((= j mc))
                                             (s32vector-set! min2 j (s32vector-ref s32 (+ c0 j 1)))))
                                         (mtp-pf min2 mc c0 (if last-chunk? (- cb 1) -1))))
                                     (lp (+ c0 cb))))))))))
                      (else
                       (c-kont-mtl-graph-prefill g s32 n-pf)))))
            (if (= rc 0)
              (begin
                (vector-set! sess 7 (s32vector-ref s32 (- n 1)))
                (vector-set! sess 8 #t)
                (vector-set! sess 9 #f)
                n)
              -4)))))))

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
           (st4     (make-u32vector 4 0))
           (rc      (c-kont-mtl-graph-step g in-tok (exact->inexact temperature) rng-seed st4)))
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
            (c-kont-mg-utf8-flush pend plen (make-u8vector 0) 0 1 out-u8)
            (let* ((raw-buf (make-u8vector 256 0))
                   (raw-len (c-kont-mg-tok-decode-raw tok next-tok raw-buf)))
              (let-values (((c-buf c-len) (if clean (clean raw-buf raw-len) (values raw-buf raw-len))))
                (c-kont-mg-utf8-flush pend plen c-buf c-len 0 out-u8))))))))))
