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

(import (only-in :tao3k/kontinuum/std/contracts/decision-head-session-capability
                 make-decision-head-model-session-capability register-decision-head-model-session-capability!)
        (only-in :tao3k/kontinuum/runtime/inference-engine/bpe-tokenizer
                 tok-decode-piece-into-u8!)
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/device-program-waves
        :tao3k/kontinuum/runtime/wavefront/gdn-lineage-pool
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/wavefront/pre-wired-expert-slab-driver
        (only-in :tao3k/kontinuum/runtime/wavefront/oopp-wave-planner
                 +oopp-prefill-rc-timeout+ oopp-run-prefill-chunks-async!
                 current-oopp-post-chunk-hook current-oopp-post-chunk-tail-window)
        (only-in :tao3k/kontinuum/std/decoding/objects
                 dyadic-causal-prefill-decompose)
        (only-in :tao3k/kontinuum/runtime/wavefront/geometric-wave-horizon
                 plan-optimal-prefill-chunks)
        :tao3k/kontinuum/runtime/wavefront/device-wave-actuator
        :tao3k/kontinuum/models/mtl-graph/session-lineage
        :tao3k/kontinuum/models/mtl-graph/dsl-primitives
        :tao3k/kontinuum/models/mtl-graph/dsl-session-core)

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
  model-session-mtp-draft-fn model-session-mtp-advance! model-session-mtp-reset! model-session-mtp-prefill-chunk! model-session-mtp-sync-b1-pre! model-session-mtp-rewind! model-session-mtp-stash-b1-cooldown! model-session-mtp-stash-non-mtp-post-cooldown! model-session-ranked-shortlist-core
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
             (pdrv      (pre-wired-expert-slab-driver-for-prog g))
             (inram?    (and (pre-wired-expert-slab-driver? pdrv)
                             (pre-wired-expert-slab-driver-inram-strided? pdrv)))
             (hrec?     (and (gpu-prog-has-recurrent? g) #t))
             (chunks    (cond
                          ((and inram? (fx>= chunk-sz 16))
                           (dyadic-causal-prefill-decompose hrec? #t n chunk-sz))
                          (else
                           (plan-optimal-prefill-chunks n chunk-sz))))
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
               (eff-s32 (if mtp-pf
                          (let ((v (make-s32vector n 0)))
                            (let lp-v ((xs eff-pids) (i 0))
                              (when (and (pair? xs) (< i n))
                                (s32vector-set! v i (car xs))
                                (lp-v (cdr xs) (+ i 1))))
                            v)
                          '#s32()))
               (mtp-synced-end st)
               (outer-pc-hook (current-oopp-post-chunk-hook))
               (outer-pc-win  (current-oopp-post-chunk-tail-window))
               ;; `SMH-3b`: Uncompacted per-chunk zero-hole `blk.N` prompt KV sync!
               ;; Syncs every uncompacted prefill chunk `[c0 .. c0 + cb)` into `blk.N`
               ;; immediately while `main-b-h4[0..cb-1]` is live, eliminating multi-chunk
               ;; zero-KV softmax dilution on 4K+ prompts while falling back to the
               ;; Lean-proven `<= 32` tail sync whenever `gpu-prog-oopp-compacted?` is `#t`.
               (mtp-pc-hook
                 (and mtp-pf
                      (lambda (p c0 cb _tot-pf)
                        (when outer-pc-hook (outer-pc-hook p c0 cb _tot-pf))
                        (when (and (not (gpu-prog-oopp-compacted? p)) (> cb 0))
                          (let* ((end-p (+ c0 cb))
                                 (mc    (if (and (>= n 2) (< c0 (- n 1)))
                                          (min cb (max 0 (- (- n 2) c0)))
                                          0))
                                 (lslot (if (>= end-p tot) (- cb 1) -1)))
                            (if (> mc 0)
                              (let ((min2 (make-s32vector mc 0)))
                                (do ((j 0 (+ j 1))) ((>= j mc))
                                  (s32vector-set! min2 j (s32vector-ref eff-s32 (+ c0 j 1))))
                                (mtp-pf min2 mc c0 lslot 0))
                              (when (>= lslot 0)
                                (mtp-pf '#s32() 0 c0 lslot 0)))
                            (set! mtp-synced-end (max mtp-synced-end end-p)))))))
               (sync-mtp-segment!
                 (lambda (seg-start seg-end)
                   (when (and mtp-pf (> seg-end seg-start)
                              (or (gpu-prog-oopp-compacted? g) (< mtp-synced-end seg-end)))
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
                         (let ((min2 (make-s32vector slen 0)))
                           (do ((j 0 (+ j 1))) ((>= j slen))
                             (s32vector-set! min2 j (s32vector-ref eff-s32 (+ sc0 j 1))))
                           (mtp-pf min2 slen sc0 lslot soff))
                         (mtp-pf '#s32() 0 sc0 lslot soff))))))
               (run-pf-seg!
                 (lambda (lo hi)
                   (if mtp-pc-hook
                     (parameterize ((current-oopp-post-chunk-hook mtp-pc-hook)
                                    (current-oopp-post-chunk-tail-window (max outer-pc-win tot)))
                       (model-session-prefill-delta! sess (take-range eff-pids lo hi) tot))
                     (model-session-prefill-delta! sess (take-range eff-pids lo hi) tot))))
               (rc1 (if (> anc st)
                      (run-pf-seg! st anc)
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
                           (run-pf-seg! anc tot)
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
