;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Model Session Lifecycle, Architecture Registry, MTP Hooks & Token Codec Core
;;; (`models/mtl-graph/dsl-session-core.ss`).

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops atomic-box-get-or-init!)
        :std/sync/concurrent
        (only-in :clan/poo/object .call)
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops utf8-decode-slice)
        (only-in :tao3k/kontinuum/std/lease/host-uma-process-lease
                 with-acquired-model-uma-lease host-uma-release-model-lease!)
        (only-in :tao3k/kontinuum/runtime/inference-engine/bpe-tokenizer
                 tok-load tok-destroy! tok-decode-piece-into-u8!)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-pipeline-objects
                 active-graph-pipeline-profile)
        :tao3k/kontinuum/runtime/wavefront/gguf-mmap-store
        :tao3k/kontinuum/runtime/wavefront/device-program
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-os-detailed-memory-telemetry
                 host-memory-telemetry-total-ram-mib)
        :tao3k/kontinuum/runtime/wavefront/device-program-waves
        :tao3k/kontinuum/runtime/wavefront/gdn-lineage-pool
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        (only-in :tao3k/kontinuum/runtime/wavefront/per-expert-sliced-driver
                 gguf-header-requests-per-expert-sliced?
                 gguf-store-supports-per-expert-sliced?)
        :tao3k/kontinuum/runtime/wavefront/pre-wired-expert-slab-driver
        (only-in :tao3k/kontinuum/runtime/wavefront/oopp-wave-planner
                 oopp-run-prefill-chunks-async!)
        (only-in :tao3k/kontinuum/std/decoding/objects
                 dyadic-causal-prefill-decompose)
        (only-in :tao3k/kontinuum/runtime/wavefront/geometric-wave-horizon
                 plan-optimal-prefill-chunks)
        :tao3k/kontinuum/runtime/wavefront/device-wave-actuator
        :tao3k/kontinuum/runtime/emmu-kv/shortlist
        :tao3k/kontinuum/models/mtl-graph/session-lineage
        :tao3k/kontinuum/models/mtl-graph/dsl-primitives)

(export
  register-model-arch!
  registered-model-arches
  mg-register-graph-mtp!
  %make-raw-piece-decoder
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
  model-session-mtp-reset!
  model-session-mtp-prefill-chunk!
  model-session-mtp-sync-b1-pre!
  model-session-mtp-rewind!
  model-session-mtp-stash-b1-cooldown!
  model-session-mtp-stash-non-mtp-post-cooldown!
  model-session-ranked-shortlist-core
  model-session-next-input-tok
  model-session-last-prompt-ids
  model-session-decode-token->utf8!
  model-session-decode-tokens->string
  model-session-begin-chat-with-encoded-tokens!
  model-session-encode-text
  model-session-begin-chat!)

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

;; Register optional native MTP hooks
;; `(vector draft-fn advance-fn reset-fn close-fn [seed-tok-fn] [prefill-chunk-fn])` for `g`.
(def (mg-register-graph-mtp! g draft-fn advance-fn reset-fn close-fn
                             (seed-tok-fn #f) (prefill-chunk-fn #f) (sync-b1-pre-fn #f) (rewind-fn #f)
                             (stash-b1-cd-fn #f) (stash-non-mtp-cd-fn #f))
  (concurrent-table-set! +graph-mtp-hooks+ g
                         (vector draft-fn advance-fn reset-fn close-fn seed-tok-fn prefill-chunk-fn sync-b1-pre-fn rewind-fn
                                 stash-b1-cd-fn stash-non-mtp-cd-fn)))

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
                   (lean-bcap (and req-sliced?
                                   (let* ((tram (host-memory-telemetry-total-ram-mib (host-os-detailed-memory-telemetry)))
                                          (lbud (ewm.resolve-active-lumi-rss-budget-mib tram))
                                          (cmib (quotient (+ (gguf-mmap-store-compute-bytes store) 1048575) 1048576)))
                                     (and (or (fx> lbud 0)
                                              (and (fx> tram 0) (> cmib (quotient (* tram 65) 100))))
                                          256))))
                   (g        (parameterize ((current-gpu-prog-initial-batch-cap lean-bcap))
                               (gpu-prog-create store max-seq-len))))
              (unless g
                (let ((tr (thread-join! tok-th)))
                  (when (and (pair? tr) (eq? (car tr) 'ok) (cdr tr))
                    (tok-destroy! (cdr tr))))
                (gguf-mmap-store-close! store)
                (error "open-model-session: failed to create device program" gguf-path arch))
              (.call (active-graph-pipeline-profile) .stage-libraries! g)
              (let* ((pdrv (and req-sliced? (pre-wired-expert-slab-driver-create g store gguf-path))))
                (let-values (((encode-turns-fn raw-eos-ids clean-bytes-fn)
                              (if pdrv
                                (parameterize ((current-gpu-prog-bind-weight-hook (pre-wired-expert-slab-driver-bind-hook pdrv)))
                                  (builder store g max-seq-len))
                                (builder store g max-seq-len))))
                  (let* ((_ (gpu-prog-reset! g))
                         (mtp (concurrent-table-ref +graph-mtp-hooks+ g #f))
                         (tenc (make-metal-tape-encoder g DispatchPolicy.)))
                    (when pdrv (pre-wired-expert-slab-driver-finalize! pdrv tenc))
                    (let* ((tr  (thread-join! tok-th))
                           (tok (and (pair? tr) (eq? (car tr) 'ok) (cdr tr))))
                      (unless tok
                        (when pdrv (pre-wired-expert-slab-driver-close! pdrv))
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
    per-expert-sliced-gpu?: req-sliced?
    pre-wired-elastic?: req-sliced?))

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
(def (model-session-mtp-stash-b1-cooldown! sess cur-tok)
  (let* ((mtp (and (> (vector-length sess) 13) (vector-ref sess 13)))
         (sf  (and mtp (> (vector-length mtp) 8) (vector-ref mtp 8))))
    (when sf (sf cur-tok))))
(def (model-session-mtp-stash-non-mtp-post-cooldown! sess out-accepted n-acc pos0)
  (let* ((mtp (and (> (vector-length sess) 13) (vector-ref sess 13)))
         (sf  (and mtp (> (vector-length mtp) 9) (vector-ref mtp 9))))
    (when sf (sf out-accepted n-acc pos0))))

(def (model-session-ranked-shortlist-core sess (cap 8192) (cjk-ratio 0.58) (ascii-ratio 0.28))
  (let* ((b   (and (> (vector-length sess) 15) (vector-ref sess 15)))
         (key (list cap cjk-ratio ascii-ratio))
         (build-core
           (lambda ()
             (let ((vocab (model-session-vocab-size sess)))
               (emmu-shortlist-build-ranked-core
                 vocab (min vocab cap)
                 (%make-raw-piece-decoder (vector-ref sess 3) (vector-ref sess 6))
                 cjk-ratio ascii-ratio (model-session-eos-ids sess))))))
    (if (not b)
      (build-core)
      (let* ((tbl (atomic-box-get-or-init! b (lambda () (make-concurrent-table 4 equal? equal?-hash))))
             (hit (and (concurrent-table? tbl) (concurrent-table-ref tbl key #f))))
        (if hit hit (let ((v (build-core))) (when (concurrent-table? tbl) (concurrent-table-set! tbl key v)) v))))))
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
                      (let* ((pdrv-b  (pre-wired-expert-slab-driver-for-prog g))
                             (inram-b (and (pre-wired-expert-slab-driver? pdrv-b)
                                           (pre-wired-expert-slab-driver-inram-strided? pdrv-b)
                                           #t))
                             (hrec-b  (and (gpu-prog-has-recurrent? g) #t))
                             (chunks  (if (and (not mtp-pf) inram-b (fx>= chunk-sz 16))
                                        (dyadic-causal-prefill-decompose hrec-b inram-b n-pf chunk-sz)
                                        (plan-optimal-prefill-chunks n-pf chunk-sz))))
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
