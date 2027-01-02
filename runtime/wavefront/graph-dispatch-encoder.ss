;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 100% Pure-Scheme 6-Backend-Agnostic GPU Dispatch-Tape Encoder (`blind-device-tape-actuator`).
;;; ZERO Metal/CUDA/C-FFI imports: packs 256B `kont_gpu_dispatch_t` POD records driven
;;; by POO `DispatchPolicy.` (`graph-dispatch-spec.ss` + `unified-wave-compiler.ss`).
(import :std/sync/concurrent
        (only-in :clan/poo/object .@ .call)
        (only-in :tao3k/kontinuum/std/lease/dispatch-residency-governor
                 dispatch-residency-tape-cache-evict? default-dispatch-residency-governor)
        (only-in :tao3k/kontinuum/std/lease/fused-prefill-verify-and-hotcore-closure fp-lmhead-row-offset)
        (only-in :tao3k/kontinuum/std/algorithms/expert-slab-single-cb-and-cold-boot-policy
                 amx-verify-gqa-pos-tier)
        (only-in :tao3k/kontinuum/std/algorithms/concurrent-tape-dag
                 dag-extract-conservative-node)
        "graph-dispatch-spec.ss" "unified-wave-compiler.ss"
        "graph-tape-core.ss" "graph-tape-dag.ss" "graph-dispatch-ops.ss")

(export +gpu-disp-bytes+ +gpu-disp-tg+ +gpu-disp-threads+ +gpu-disp-indirect+ +gpu-disp-blit-copy+ +gpu-disp-blit-zero+
        +gpu-buf-scratch+ +gpu-buf-weight+ +gpu-buf-none+ +gpu-op-meta-u32s+ DispatchPolicy. (struct-out graph-tape-encoder)
        new-graph-tape-encoder graph-tape-set-policy! graph-tape-adapt-residency! graph-tape-invalidate-library! graph-tape-invalidate-tapes! graph-tape-invalidate-b1-tapes! graph-tape-cache-stats
        graph-tape-set-shortlist! graph-tape-set-shortlist-q6kgpu! graph-tape-clear-shortlist! graph-tape-shortlist-q4gpu-buf-id graph-tape-shortlist-q4gpu-len graph-tape-shortlist-q6kgpu-buf-id graph-tape-shortlist-q6kgpu-len graph-tape-set-op-rewriter! graph-tape-clear-op-rewriter! current-graph-tape-pos0 graph-tape-set-rewriter-subtag! graph-tape-clear-rewriter-subtag! graph-tape-rewriter-subtags
        graph-tape-set-post-op-hook! graph-tape-clear-post-op-hook! graph-tape-set-pre-submit-hook! graph-tape-clear-pre-submit-hook! graph-tape-run-pre-submit!
        graph-tape-set-range-submit-hook! graph-tape-clear-range-submit-hook! graph-tape-has-range-submit-hook?
        graph-tape-set-oopp-moe-hook! graph-tape-clear-oopp-moe-hook! graph-tape-oopp-moe-hook graph-tape-append-raw-tape!
        graph-tape-set-moe-rho-buf! graph-tape-clear-moe-rho-buf! graph-tape-set-moe-verify-count! graph-tape-clear-moe-verify-count! graph-tape-reset-wave-cursor!
        graph-tape-set-oopp-kv-hooks! graph-tape-oopp-compacted? graph-tape-patch-oopp-kv-pos! graph-tape-begin-oopp-wave! graph-tape-emit-oopp-tg! graph-tape-encode-oopp-op! graph-tape-encode-oopp-range! graph-tape-encode-oopp-rmsnorm-override! graph-tape-oopp-record-conservative-range! graph-tape-submit-oopp-wave!
        graph-tape-encode-range! graph-tape-compile-or-patch-range!
        graph-tape-compile-or-patch-concurrent-range!
        graph-tape-compile-or-patch-concurrent-range-with-patches!
        graph-tape-submit-range-raw! graph-tape-submit-range!
        save-recur-compute-copy-admissible?
        graph-tape-dag-lookup graph-tape-compile-stitched-concurrent-tape!
        graph-tape-clone-template-with-dag!
        *graph-tape-enable-concurrent-dag* graph-tape-dag-stats graph-tape-dag-reset-stats!)

;; Direct single-CB OOPP wave emission primitives for `oopp-wave-planner.ss`.
;; Unified with both `SuperstageFusionRewriter` (`graph-tape-encode-oopp-range!`)
;; and exact Coffman-Bernstein `Concurrent-DAG` compilation (`graph-tape-submit-oopp-wave!`).
(def (graph-tape-begin-oopp-wave! (enc : graph-tape-encoder))
  (%sync-poo-caches! enc) (set! (graph-tape-encoder-tape-len enc) 0)
  (tape-patch-collector-reset! (graph-tape-encoder-patch-col enc))
  (graph-tape-dag-reset! enc)
  (graph-tape-reset-wave-cursor! enc))
(def (graph-tape-emit-oopp-tg! (enc : graph-tape-encoder) fn-name gx gy bx bufs-spec imms)
  (let ((pid (%pso enc 1 fn-name))
        (bufs (map (lambda (s)
                     (let ((slot (car s)) (kind (cadr s)) (id (caddr s)) (off (if (pair? (cdddr s)) (cadddr s) 0)))
                       (list slot (case kind ((scratch) (%h-scratch id)) ((weight) (%h-weight id))
                                        ((rt) (%rt-slot enc id)) (else +gpu-buf-none+)) off)))
                   bufs-spec)))
    (when pid
      (let ((r0 (graph-tape-encoder-tape-len enc)))
        (%emit-tg! enc pid gx gy 1 bx 1 1 bufs imms)
        (%record-oopp-tg-dag-node! enc r0 fn-name bufs)))))
(def (graph-tape-encode-oopp-op! (enc : graph-tape-encoder) (op-i : :fixnum)
                                 (B : :fixnum) (pos0 : :fixnum) (oopp-rope? #f) (router-imms #f))
  (let* ((op   (%get-op enc op-i))
         (rec0 (graph-tape-encoder-tape-len enc))
         (ph   (graph-tape-encoder-post-op-hook enc)))
    (%encode-one-op! enc (graph-tape-encoder-policy-snap enc) (graph-tape-encoder-patch-col enc)
                     op B pos0 #f 0 0 0 oopp-rope? router-imms)
    (let ((rec1 (graph-tape-encoder-tape-len enc)))
      (when ph
        ((cdr ph) op-i op B
                  (lambda (pso gx gy gz bx by bz bufs imms . _extra) (%emit-tg! enc pso gx gy gz bx by bz bufs imms))
                  (lambda () (void))))
      (%record-op-dag-nodes! enc op rec0 rec1 (graph-tape-encoder-tape-len enc) 0))))
(def (graph-tape-encode-oopp-range! (enc : graph-tape-encoder) (op-start : :fixnum) (op-end : :fixnum)
                                    (B : :fixnum) (pos0 : :fixnum) (oopp-rope? #f)
                                    (omh-fn #f) (layer-idx : :fixnum := 0))
  (let* ((ps      (graph-tape-encoder-policy-snap enc))
         (col     (graph-tape-encoder-patch-col enc))
         (rw-fn   (let ((rw (graph-tape-encoder-op-rewriter enc))) (and rw (cdr rw))))
         (post-fn (let ((ph (graph-tape-encoder-post-op-hook enc))) (and ph (cdr ph))))
         (emit-t  (lambda (pso gx gy gz bx by bz bufs imms . _bp)
                    (%emit-tg! enc pso gx gy gz bx by bz bufs imms)))
         (ndy!    (lambda () (void))))
    (let lp ((i op-start))
      (when (fx< i op-end)
        (let ((rec0 (graph-tape-encoder-tape-len enc)))
          (if (and omh-fn (omh-fn enc layer-idx i B))
            (begin
              (%record-oopp-conservative-range-dag-nodes! enc rec0 (graph-tape-encoder-tape-len enc))
              (lp (fx+ i 1)))
            (let* ((op  (%get-op enc i))
                   ;; Bound multi-op rewriter window strictly before any MoE op (`9`/`10`) when `omh-fn` is active.
                   (rem (if (not omh-fn)
                          (fx- op-end i)
                          (let rlp ((k 1) (lim (fxmin 4 (fx- op-end i))))
                            (if (fx>= k lim)
                              (fx- op-end i)
                              (let ((kk (u32vector-ref (%get-op enc (fx+ i k)) 0)))
                                (if (or (fx= kk 9) (fx= kk 10)) k (rlp (fx+ k 1) lim)))))))
                   (rw-n (if rw-fn (rw-fn i op B emit-t rem) 0)))
              (if (fx> rw-n 0)
                (let ((rec1 (graph-tape-encoder-tape-len enc)))
                  (when post-fn
                    (do ((j i (fx+ j 1))) ((fx>= j (fx+ i rw-n)))
                      (post-fn j (%get-op enc j) B emit-t ndy!)))
                  (%record-op-dag-nodes! enc op rec0 rec1 (graph-tape-encoder-tape-len enc) rw-n)
                  (lp (fx+ i rw-n)))
                (begin
                  (%encode-one-op! enc ps col op B pos0 #f 0 0 0 oopp-rope? #f)
                  (let ((rec1 (graph-tape-encoder-tape-len enc)))
                    (when post-fn (post-fn i op B emit-t ndy!))
                    (%record-op-dag-nodes! enc op rec0 rec1 (graph-tape-encoder-tape-len enc) 0))
                  (lp (fx+ i 1)))))))))))
(def (graph-tape-encode-oopp-rmsnorm-override! (enc : graph-tape-encoder) (op-i : :fixnum) (src-buf : :fixnum) (B : :fixnum))
  (let* ((op    (%get-op enc op-i))
         (r0    (graph-tape-encoder-tape-len enc))
         (src-h (%h-scratch src-buf))
         (dst-h (%h-scratch (u32vector-ref op 2))))
    (%emit-tg! enc (%pso enc 1 "mg_rmsnorm_b") B 1 1 256 1 1
               `((0 ,src-h) (1 ,(%h-weight (u32vector-ref op 9))) (2 ,dst-h))
               `((3 ,(u32vector-ref op 25)) (4 ,(u32vector-ref op 33)) (5 ,(if (%has-w? (u32vector-ref op 9)) 1 0))))
    (%record-oopp-rmsnorm-override-dag-node! enc r0 src-h dst-h)))
(def (graph-tape-oopp-record-conservative-range! (enc : graph-tape-encoder) (r0 : :fixnum) (r1 : :fixnum))
  (%record-oopp-conservative-range-dag-nodes! enc r0 r1))
(def (graph-tape-submit-oopp-wave! (enc : graph-tape-encoder))
  (let-values (((sub-tape sub-nd) (graph-tape-compile-oopp-concurrent-tape! enc)))
    ((graph-tape-encoder-submit-tape-fn enc) sub-tape sub-nd 0)))

;; Encode ops `[op-start, op-end)` into `enc`'s reusable 256B-aligned POD tape.
(def (graph-tape-encode-range! (enc : graph-tape-encoder) (op-start : :fixnum) (op-end : :fixnum)
                               (B : :fixnum) (pos0 : :fixnum) (run-lm? : :boolean) (akb : :fixnum))
  (let* ((ws (graph-tape-encoder-ws4 enc)) (_ ((graph-tape-encoder-wave-state-fn enc) ws))
         (save-rec? (not (fx= (u32vector-ref ws 0) 0))) (gdn-ro-mode (u32vector-ref ws 1))
         (n-recur-gdn (u32vector-ref ws 2)) (has-ple-snap? (not (fx= (u32vector-ref ws 3) 0)))
         (active-topk (bitwise-and akb #xFF)) (expert-budget (bitwise-and (arithmetic-shift akb -8) #xFF))
         (nops (graph-tape-encoder-n-ops enc)) (ps (graph-tape-encoder-policy-snap enc))
         (col (graph-tape-encoder-patch-col enc)) (comp? (%enc-oopp-compacted? enc))
         (lkv (and comp? (let ((fn (graph-tape-encoder-oopp-kv-pos-fn enc))) (and fn (fn)))))
         (alidx (and comp? (let ((fn (graph-tape-encoder-oopp-attn-lidx-fn enc))) (and fn (fn)))))
         (qkv-i 0) (att-i 0))
    (set! (graph-tape-encoder-tape-len enc) 0) (set! (graph-tape-encoder-active-topk enc) active-topk) (tape-patch-collector-reset! col)
    (graph-tape-dag-reset! enc)
    (unless (policy-snapshot-dyadic-compatible? ps) (tape-patch-collector-mark-non-dyadic! col))
    (when (fx= op-start 0)
      (graph-tape-reset-wave-cursor! enc)
      (cond ((fx> gdn-ro-mode 0) (when has-ple-snap? (%emit-snap-rec! enc #t)))
            (save-rec? (%emit-snap-rec! enc #f))))
    (let ((rw-fn   (let ((rw (graph-tape-encoder-op-rewriter enc))) (and rw (cdr rw))))
          (post-fn (let ((ph (graph-tape-encoder-post-op-hook enc))) (and ph (cdr ph))))
          (emit-t  (lambda (pso gx gy gz bx by bz bufs imms . bp) (let ((base (%emit-tg! enc pso gx gy gz bx by bz bufs imms))) (when (pair? bp) (tape-patch-record-batch-ceil-div! col (fx+ base 8) (car bp) (cadr bp)) (tape-patch-record-batch-mul! col (fx+ base (caddr bp)) 1)) base)))
          (ndy!    (lambda () (tape-patch-collector-mark-non-dyadic! col))))
      (parameterize ((current-graph-tape-pos0 pos0))
      (let lp ((i op-start))
        (when (fx< i op-end)
          (let* ((op   (%get-op enc i))
                 (k0   (u32vector-ref op 0))
                 (lm-ok? (or (not (fx= k0 20))
                             (and run-lm?
                                  (not (and (dispatch-policy-snapshot-enable-shortlist? ps)
                                            (fx>= (graph-tape-encoder-shortlist-buf-id enc) 0)
                                            (fx> (graph-tape-encoder-shortlist-len enc) 0)))))))
            (when save-rec?
              (cond
                ((and (fx= k0 16) has-ple-snap?)
                 (%emit-blit-batch! enc col (%h-scratch (u32vector-ref op 1)) (%rt-vec-slot enc 6 0) B (u32vector-ref op 37))
                 (%emit-blit-batch! enc col (%h-scratch (u32vector-ref op 2)) (%rt-vec-slot enc 6 1) B (u32vector-ref op 38))
                 (%emit-blit-batch! enc col (%h-scratch (u32vector-ref op 3)) (%rt-vec-slot enc 6 2) B (u32vector-ref op 39)))
                ((fx= k0 17)
                 (let ((gi (let glp ((j 0) (c 0)) (if (fx>= j i) c (glp (fx+ j 1) (if (fx= (u32vector-ref (%get-op enc j) 0) 17) (fx+ c 1) c))))))
                   (when (fx< gi n-recur-gdn)
                     (set! (graph-tape-encoder-gdn-idx enc) (fx+ gi 1))
                     (%emit-blit-batch! enc col (%h-scratch (u32vector-ref op 1)) (%rt-vec-slot enc 4 gi) B (u32vector-ref op 37))
                     (when (fx< (fx+ i 2) nops)
                       (let ((op2 (%get-op enc (fx+ i 2))))
                         (when (fx= (u32vector-ref op2 0) 19)
                           (%emit-blit-batch! enc col (%h-scratch (u32vector-ref op2 2)) (%rt-vec-slot enc 5 gi) B (u32vector-ref op2 38))))))))))
            (let* ((rec0   (graph-tape-encoder-tape-len enc))
                   (b-rev0 (tape-patch-collector-batch-rev col))
                   (rw-n (if (and rw-fn lm-ok?) (rw-fn i op B emit-t (fx- op-end i)) 0)))
              (if (fx> rw-n 0)
                (let ((rec1 (graph-tape-encoder-tape-len enc)))
                  ;; Fail-closed default: mark non-dyadic ONLY if the `op-rewriter` did NOT
                  ;; register explicit batch patches (`B > 1` dyadic-safe rewriters such as
                  ;; `CertifiedSuper32` + `CertifiedMimoSplitK` stay 100% dyadic tape-cached!).
                  (when (and (fx> B 1) (eq? (tape-patch-collector-batch-rev col) b-rev0))
                    (ndy!))
                  (when post-fn
                    (do ((j i (fx+ j 1))) ((fx>= j (fx+ i rw-n)))
                      (post-fn j (%get-op enc j) B emit-t ndy!)))
                  (%record-op-dag-nodes! enc op rec0 rec1 (graph-tape-encoder-tape-len enc) rw-n)
                  (lp (fx+ i rw-n)))
                (let* ((eff-pos (cond
                                  ((and comp? lkv alidx (fx= k0 6) (fx< qkv-i (vector-length alidx)))
                                   (let ((p (u32vector-ref lkv (vector-ref alidx qkv-i)))) (set! qkv-i (fx+ qkv-i 1)) p))
                                  ((and comp? lkv alidx (fx= k0 7) (fx< att-i (vector-length alidx)))
                                   (let ((p (u32vector-ref lkv (vector-ref alidx att-i)))) (set! att-i (fx+ att-i 1)) p))
                                  (else pos0))))
                  (%encode-one-op! enc ps col op B eff-pos run-lm? active-topk expert-budget gdn-ro-mode comp?)
                  (let ((rec1 (graph-tape-encoder-tape-len enc)))
                    (when post-fn (post-fn i op B emit-t ndy!))
                    (%record-op-dag-nodes! enc op rec0 rec1 (graph-tape-encoder-tape-len enc) 0))
                  (lp (fx+ i 1))))))))))
    (graph-tape-encoder-tape-len enc)))

(def (%compile-or-patch-range-with-tpl! (enc : graph-tape-encoder) (op-start : :fixnum) (op-end : :fixnum)
                                        (B : :fixnum) (pos0 : :fixnum) (run-lm? : :boolean) (akb : :fixnum))
  (%sync-poo-caches! enc)
  (let* ((ws (graph-tape-encoder-ws4 enc)) (_ ((graph-tape-encoder-wave-state-fn enc) ws))
         (save-r (u32vector-ref ws 0)) (gdn-ro (u32vector-ref ws 1))
         (ps (graph-tape-encoder-policy-snap enc)) (comp? (%enc-oopp-compacted? enc)))
    (if (not (dispatch-policy-snapshot-enable-tape-cache? ps))
      (let ((nd (graph-tape-encode-range! enc op-start op-end B pos0 run-lm? akb)))
        (values (graph-tape-encoder-tape-u8 enc) nd save-r #f))
      (begin
        (when (fx= op-start 0) (graph-tape-reset-wave-cursor! enc))
        (let* ((b-cls  (if (and (fx>= B 1) (fx<= B +uwc-max-hardware-batch+)) (dyadic-batch-class B) B))
               ;; Shortlist buffer/length ONLY affect op 20 (`LM_HEAD_ARGMAX`) when `run-lm? = #t`;
               ;; masking them on body sub-ranges (`run-lm? = #f`) eliminates 30-40 spurious misses
               ;; across every shortlist transition.
               (sl-b   (if run-lm? (graph-tape-encoder-shortlist-buf-id enc) -1))
               (sl-l   (if run-lm? (graph-tape-encoder-shortlist-len enc) 0))
               (sl-q4b (if run-lm? (graph-tape-shortlist-q4gpu-buf-id enc) -1))
               (sl-q4l (if run-lm? (graph-tape-shortlist-q4gpu-len enc) 0))
               (sl-q6b (if run-lm? (graph-tape-shortlist-q6kgpu-buf-id enc) -1))
               (sl-q6l (if run-lm? (graph-tape-shortlist-q6kgpu-len enc) 0))
               (tokb   (%rt-slot enc 0)) (mtmp (%rt-slot enc 3)) (gdn0 (if (fx= op-start 0) 0 (graph-tape-encoder-gdn-idx enc)))
               (rh-b   (graph-tape-encoder-moe-rho-buf-id enc))
               (vc-tag (let ((vc (graph-tape-encoder-moe-verify-count enc)))
                         (if (and (fx> vc 0) (fx< vc B)) (cons vc (graph-tape-encoder-moe-confine-buf-id enc)) #f)))
               (rw-tag (let ((rw (graph-tape-encoder-op-rewriter enc)) (ph (graph-tape-encoder-post-op-hook enc)) (st (concurrent-table-ref +graph-tape-rewriter-subtags+ enc #f)))
                         (and (or rw ph st) (if st (vector (and rw (car rw)) (and ph (car ph)) st) (cons (and rw (car rw)) (and ph (car ph)))))))
               (lm-tag (if run-lm? (fp-lmhead-row-offset B) 0))
               (aq-tag (amx-verify-gqa-pos-tier B pos0))
               (dkey   (list 'dyadic op-start op-end b-cls run-lm? akb sl-b sl-l sl-q4b sl-q4l save-r gdn-ro tokb mtmp gdn0 rh-b vc-tag rw-tag (prefill-audit-exact?) comp? lm-tag aq-tag sl-q6b sl-q6l))
               (ekey   (list 'exact  op-start op-end B     run-lm? akb sl-b sl-l sl-q4b sl-q4l save-r gdn-ro tokb mtmp gdn0 rh-b vc-tag rw-tag (prefill-audit-exact?) comp? lm-tag aq-tag sl-q6b sl-q6l))
               (ht     (graph-tape-encoder-tape-cache enc)) (hit (or (hash-get ht dkey) (hash-get ht ekey))))
          (if hit
            (begin
              (set! (graph-tape-encoder-cache-hits enc) (fx+ (graph-tape-encoder-cache-hits enc) 1))
              (apply-tape-template-patches! hit pos0 B)
              (when comp?
                (%enc-patch-oopp-kv-pos! enc (compiled-tape-template-tape-u8 hit)
                                         (compiled-tape-template-pos0-offs hit)
                                         (compiled-tape-template-pos0p1-offs hit)))
              (set! (graph-tape-encoder-last-E enc) (compiled-tape-template-end-E hit))
              (set! (graph-tape-encoder-last-k enc) (compiled-tape-template-end-k hit))
              (set! (graph-tape-encoder-last-tw-buf enc) (compiled-tape-template-end-tw-buf hit))
              (set! (graph-tape-encoder-gdn-idx enc) (compiled-tape-template-end-gdn hit))
              (when (fx> (compiled-tape-template-end-lm-nb hit) 0)
                (set! (graph-tape-encoder-last-lm-nb enc) (compiled-tape-template-end-lm-nb hit)))
              (values (compiled-tape-template-tape-u8 hit) (compiled-tape-template-n-dispatches hit) save-r hit))
            (let* ((nd (graph-tape-encode-range! enc op-start op-end B pos0 run-lm? akb))
                   (nb (fx* nd +gpu-disp-bytes+)) (cp (make-u8vector nb 0)))
              (set! (graph-tape-encoder-cache-misses enc) (fx+ (graph-tape-encoder-cache-misses enc) 1))
              (subu8vector-move! (graph-tape-encoder-tape-u8 enc) 0 nb cp 0)
              (let-values (((p0-vec p1-vec bt-vec non-dyadic?)
                            (tape-patch-collector-freeze (graph-tape-encoder-patch-col enc))))
                (let ((tpl (make-compiled-tape-template
                             cp nd p0-vec p1-vec bt-vec B
                             (graph-tape-encoder-last-E enc) (graph-tape-encoder-last-k enc)
                             (graph-tape-encoder-last-tw-buf enc) (graph-tape-encoder-gdn-idx enc)
                             (graph-tape-encoder-last-lm-nb enc))))
                  (let ((max-tc (:- (.@ (graph-tape-encoder-policy enc) tape-cache-max-entries) :fixnum)))
                    (when (dispatch-residency-tape-cache-evict? (hash-length ht) max-tc)
                      (%clear-enc-dag-meta! enc)
                      (hash-clear! ht) (.call (default-dispatch-residency-governor) record-tape-eviction!)))
                  (graph-tape-dag-freeze! enc cp nd dag-extract-conservative-node)
                  (hash-put! ht (if non-dyadic? ekey dkey) tpl)
                  (values cp nd save-r tpl))))))))))

(def (graph-tape-compile-or-patch-range! (enc : graph-tape-encoder) (op-start : :fixnum) (op-end : :fixnum)
                                         (B : :fixnum) (pos0 : :fixnum) (run-lm? : :boolean) (akb : :fixnum))
  (let-values (((tape nd save-r _tpl)
                (%compile-or-patch-range-with-tpl! enc op-start op-end B pos0 run-lm? akb)))
    (values tape nd save-r)))

;; O(1)-cached Concurrent-DAG range compiler for stitched 1-CB callers (`exact-lmhead-pruner`,
;; `compiler-hc-mtp`, `mimo-bulk-suffix-prefill`, etc.). Returns `(values submit-tape submit-nd save-r concurrent?)`.
(def (graph-tape-compile-or-patch-concurrent-range!
       (enc : graph-tape-encoder) (op-start : :fixnum) (op-end : :fixnum)
       (B : :fixnum) (pos0 : :fixnum) (run-lm? : :boolean) (akb : :fixnum))
  (let-values (((raw-tape raw-nd save-r tpl)
                (%compile-or-patch-range-with-tpl! enc op-start op-end B pos0 run-lm? akb)))
    (let-values (((sub-tape sub-nd)
                  (graph-tape-resolve-concurrent-tape! enc raw-tape raw-nd tpl pos0 B)))
      (values sub-tape sub-nd save-r (not (eq? sub-tape raw-tape))))))

;; Same as `graph-tape-compile-or-patch-concurrent-range!`, also returning exact
;; `pos0` & `pos0+1` byte-offset patch vectors (`u32vector`) of the returned tape
;; so multi-step callers (`compiler-hc-mtp-rollout`) can cache & `O(cap)`-patch!
(def (graph-tape-compile-or-patch-concurrent-range-with-patches!
       (enc : graph-tape-encoder) (op-start : :fixnum) (op-end : :fixnum)
       (B : :fixnum) (pos0 : :fixnum) (run-lm? : :boolean) (akb : :fixnum))
  (let-values (((raw-tape raw-nd save-r tpl)
                (%compile-or-patch-range-with-tpl! enc op-start op-end B pos0 run-lm? akb)))
    (let-values (((sub-tape sub-nd)
                  (graph-tape-resolve-concurrent-tape! enc raw-tape raw-nd tpl pos0 B)))
      (let* ((conc?   (not (eq? sub-tape raw-tape)))
             (eff-tpl (if conc?
                        (let ((h (graph-tape-conc-tpl-lookup raw-tape)))
                          (if (compiled-tape-template? h) h tpl))
                        tpl))
             (p0v     (if (compiled-tape-template? eff-tpl)
                        (compiled-tape-template-pos0-offs (:- eff-tpl compiled-tape-template))
                        (make-u32vector 0)))
             (p1v     (if (compiled-tape-template? eff-tpl)
                        (compiled-tape-template-pos0p1-offs (:- eff-tpl compiled-tape-template))
                        (make-u32vector 0))))
        (values sub-tape sub-nd p0v p1v save-r conc?)))))

(def (graph-tape-submit-range-raw! (enc : graph-tape-encoder) (op-start : :fixnum) (op-end : :fixnum) (B : :fixnum) (pos0 : :fixnum) (run-lmhead : :fixnum) (akb : :fixnum))
  (let-values (((raw-tape raw-nd save-r tpl)
                (%compile-or-patch-range-with-tpl! enc op-start op-end B pos0 (not (fx= run-lmhead 0)) akb)))
    (let-values (((sub-tape sub-nd)
                  (graph-tape-resolve-concurrent-tape! enc raw-tape raw-nd tpl pos0 B)))
      ((graph-tape-encoder-submit-tape-fn enc) sub-tape sub-nd
       (if (and (not (fx= save-r 0)) (fx= op-end (graph-tape-encoder-n-ops enc))) 1 0)))))
(def (graph-tape-submit-range! (enc : graph-tape-encoder) (op-start : :fixnum) (op-end : :fixnum) (B : :fixnum) (pos0 : :fixnum) (run-lmhead : :fixnum) (akb : :fixnum))
  (let ((lm? (not (fx= run-lmhead 0))) (rh (concurrent-table-ref +graph-tape-range-hooks+ enc #f)))
    (graph-tape-run-pre-submit! enc op-start op-end B pos0 lm? akb)
    (if rh (rh enc op-start op-end B pos0 run-lmhead akb) (graph-tape-submit-range-raw! enc op-start op-end B pos0 run-lmhead akb))))
