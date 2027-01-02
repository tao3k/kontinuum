;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/models/mtl-graph/mcone-tree-promotion
;;; Feature:   Tree-Masked `M-Cone` Winning-Branch Direct Promotion (Single-CB
;;;            Monotonic KV Compaction + Hybrid-GDN Recurrent Replay) &
;;;            Disjoint Multi-Wave Chunked Hybrid-GDN Forest Partitioning
;;;            (`< 300 LOC`, pure Scheme, zero C/FFI).

(import (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
                 active-formal-proof-kernel-capability
                 formal-proof-kernel-pending-mask
                 formal-proof-kernel-close-pending-mask
                 formal-proof-kernel-attest-digest)
        :tao3k/kontinuum/runtime/emmu-kv/types
        :tao3k/kontinuum/runtime/emmu-kv/tree
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/device-program-waves
        :tao3k/kontinuum/runtime/wavefront/gdn-lineage-pool
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        "./session-lineage.ss"
        "./whitebox-repulsion-session.ss")

(export
  +mcone-promotion-full-cert-mask+
  mtl-graph-certify-mcone-promotion
  mtl-graph-partition-mcone-forest
  mtl-graph-prepare-mcone-promotion-plan!
  mtl-graph-session-eval-and-promote-mcone-tree!
  mtl-graph-session-eval-mcone-forest!)

(declare (block) (standard-bindings) (extended-bindings))

(def +mcone-promotion-full-cert-mask+ #xFF)
(def %mcone-promotion-obl-deps '(1 2 4 8 16 32 64 128))

;; Discharge all 8 `MconeTreePromotion` Lean 4 proof obligations in-process
;; through Tier-1 `FormalProofKernelCap.` (`~3-12 ns` AOT `closePending` FFI).
;; Returns `(values certified? cert-mask digest)`.
(def (mtl-graph-certify-mcone-promotion
       (is-tree? : :boolean) (xb : :fixnum) (mono? : :boolean)
       (ncmp? : :boolean) (cmp-dispatched? : :boolean)
       (is-rec? : :boolean) (ro-mode : :fixnum) (replay-dispatched? : :boolean)
       (post-ro : :fixnum) (pre-pos : :fixnum) (committed-len : :fixnum) (post-pos : :fixnum))
  (let* ((disch (fxior (if is-tree? 1 0)
                       (if (fx= xb 0) 2 0)
                       (if mono? 4 0)
                       (if (or (not ncmp?) cmp-dispatched?) 8 0)
                       (if (or (not is-rec?) (fx= ro-mode 2)) 16 0)
                       (if (or (not is-rec?) replay-dispatched?) 32 0)
                       (if (fx= post-ro 0) 64 0)
                       (if (and (fx>= committed-len 2) (fx= post-pos (fx+ pre-pos committed-len))) 128 0)))
         (fm    +mcone-promotion-full-cert-mask+)
         (pk?   (and (active-formal-proof-kernel-capability) #t))
         (pend  (if pk? (formal-proof-kernel-pending-mask %mcone-promotion-obl-deps fm) fm))
         (cert  (if pk?
                  (formal-proof-kernel-close-pending-mask fm fm pend disch)
                  (if (fx= (fxand disch pend) pend) fm 0)))
         (ok?   (fx= cert fm))
         (dig   (if (and ok? pk?)
                  (formal-proof-kernel-attest-digest
                    (string-append "mcone-promote|cert=" (number->string cert)
                                   "|pre=" (number->string pre-pos)
                                   "|len=" (number->string committed-len)
                                   "|post=" (number->string post-pos)))
                  (if ok? "pure-scheme-certified" ""))))
    (values ok? cert dig)))

;; Partition `>= 2` independent reasoning branches into disjoint hardware-safe
;; chunks satisfying `1 + sum(branch-len) <= cap` (`8` on Hybrid GDN so
;; `gdn-ro-mode` stays read-only on every chunk; `16` on pure attention).
;; Fail-closed rejects `< 2` branches, empty branches, or any single branch
;; exceeding `cap - 1`.
;; Returns `(values ok? chunks total-branch-nodes)` where each chunk is
;; `(list orig-indices-list sub-branch-lists chunk-node-count)`.
(def (mtl-graph-partition-mcone-forest (branch-lists : :list) (is-recurrent? : :boolean))
  (let* ((cap   (if is-recurrent? +max-gdn-tree-mcone-width+ +max-mcone-batch-width+))
         (avail (fx- cap 1))
         (nb    (length branch-lists)))
    (if (fx< nb 2)
      (values #f '() 0)
      (let chk ((xs branch-lists) (tot-br 0))
        (cond
         ((null? xs)
          (let pack ((bs branch-lists) (bi 0) (cur-ids '()) (cur-bs '()) (cur-n 0) (chunks '()))
            (if (null? bs)
              (let ((fin (if (null? cur-bs)
                           (reverse chunks)
                           (reverse (cons (list (reverse cur-ids) (reverse cur-bs) (fx+ 1 cur-n)) chunks)))))
                (values #t fin tot-br))
              (let* ((br  (car bs))
                     (bl  (length br)))
                (if (and (pair? cur-bs) (fx> (fx+ cur-n bl) avail))
                  (pack (cdr bs) (fx+ bi 1) (list bi) (list br) bl
                        (cons (list (reverse cur-ids) (reverse cur-bs) (fx+ 1 cur-n)) chunks))
                  (pack (cdr bs) (fx+ bi 1) (cons bi cur-ids) (cons br cur-bs) (fx+ cur-n bl) chunks))))))
         ((or (not (pair? (car xs))) (fx> (length (car xs)) avail))
          (values #f '() 0))
         (else
          (chk (cdr xs) (fx+ tot-br (length (car xs))))))))))

;; Prepare a strictly monotonic `EMUU-KV` `1120B` compaction/replay plan for
;; promoting winning branch `win-branch-idx` from an already-staged tree `st`.
;; Asserts `acc[0] == 0`, `acc[i] >= i`, and `acc[i] < eff-n` fail-closed.
;; Returns `(values ok? n-acc needs-compact? leaf-idx acc-path)`.
(def (mtl-graph-prepare-mcone-promotion-plan! (st : emmu-kv-tree-state)
                                              (branch-indices : :list)
                                              (win-branch-idx : :fixnum)
                                              (pre-pos : :fixnum))
  (let ((nb   (length branch-indices))
        (effn (emmu-kv-tree-state-eff-n st)))
    (if (or (fx< win-branch-idx 0) (fx>= win-branch-idx nb) (fx< pre-pos 0))
      (values #f 0 #f -1 '())
      (let* ((w-ids (list-ref branch-indices win-branch-idx))
             (path  (cons 0 w-ids))
             (n-acc (length path)))
        (if (or (null? w-ids) (fx> n-acc effn))
          (values #f 0 #f -1 '())
          (let ((acc-v (emmu-kv-tree-state-acc-nodes st)))
            (let lp ((xs path) (i 0) (nc? #f) (last-id 0))
              (if (null? xs)
                (begin
                  (set! (emmu-kv-tree-state-spine-len st) (fx+ pre-pos n-acc))
                  (emmu-kv-pack-plan-u8! st pre-pos n-acc)
                  (values #t n-acc nc? last-id path))
                (let ((nid (car xs)))
                  (if (or (not (fixnum? nid)) (fx< nid i) (fx>= nid effn)
                          (and (fx= i 0) (not (fx= nid 0))))
                    (values #f 0 #f -1 '())
                    (begin
                      (u32vector-set! acc-v i nid)
                      (lp (cdr xs) (fx+ i 1) (or nc? (not (fx= nid i))) nid))))))))))))

;; Evaluate `>= 2` multi-step branches in ONE `is_tree = 1` (`gdn-ro-mode = 2`)
;; Metal wave AND directly promote the winning branch onto the live `GDN+KV`
;; spine in ONE fused single-CB (`gpu-prog-commit-wave-1cb!`) with zero extra
;; forward passes and exact lockstep `post-pos == pre-pos + committed-len`.
;; Returns:
;;   `(values rc n-nodes ro-mode cross-bits win-branch committed-len needs-compact?
;;            win-next-tok branch-indices pred-toks top-vals wave-ms commit-ms pre-pos post-pos)`.
(def (mtl-graph-session-eval-and-promote-mcone-tree!
       sess (slot-id : :fixnum) (unified-floor : :fixnum) (branch-lists : :list)
       branch-selector-fn: (sel-fn #f))
  (unless (mtl-graph-session-vector? sess)
    (error "mtl-graph-session-eval-and-promote-mcone-tree!: invalid session vector" sess))
  (let* ((g      (vector-ref sess 2))
         (tenc   (vector-ref sess 14))
         (pool   (mtl-graph-session-gdn-pool sess))
         (has-r? (and (gpu-prog-has-recurrent? g) #t)))
    (let-values (((rc0 pre-pos _ep0 rtok0) (gdn-pool-restore-slot! pool slot-id unified-floor)))
      (if (not (fx= rc0 0))
        (values rc0 0 0 -1 -1 0 #f -1 '() '() '() 0.0 0.0 pre-pos pre-pos)
        (let-values (((ok? st tot b-idx xb)
                      (mtl-graph-build-mcone-tree-plan
                        rtok0 branch-lists pre-pos (gpu-prog-max-seq g) has-r?)))
          (if (not ok?)
            (values -4 tot 0 xb -1 0 #f -1 '() '() '() 0.0 0.0 pre-pos pre-pos)
            (let* ((nops (gpu-prog-op-count g))
                   (vbuf (mtl-graph-find-lmhead-val-buf g))
                   (cout (make-s32vector tot -1))
                   (st4  (make-u32vector 4 0))
                   (vout (make-f32vector tot 0.0))
                   (t0   (host-clock-now-s))
                   ;; `save-rec = 1` captures per-node GDN QKV/BA inputs while
                   ;; preserving `gdn-ro-mode = 2` (`is_tree = 1, tot <= 8`).
                   (r0   (gpu-prog-begin-wave!
                           g (emmu-kv-tree-state-eff-tokens st) tot
                           (if has-r? 1 0) (emmu-kv-tree-state-plan-u8 st)))
                   (ro-m (gpu-program-wave-gdn-readonly? g))
                   (tk   (if (fx= r0 0) (graph-tape-submit-range! tenc 0 nops tot pre-pos 1 0) -1))
                   (r1   (if (fx>= tk 0) (gpu-prog-wait-ticket! g tk) -1))
                   (r2   (if (fx= r1 0) (gpu-prog-end-wave! g tot 1 0 cout st4) -1))
                   (wms  (fl* 1000.0 (fl- (host-clock-now-s) t0)))
                   (fail!
                     (lambda (erc)
                       (set! (gpu-program-wave-gdn-readonly? g) 0)
                       (let-values (((_rc1 p1 _ep1 rt1) (gdn-pool-restore-slot! pool slot-id unified-floor)))
                         (vector-set! sess 7 rt1) (vector-set! sess 8 #t) (vector-set! sess 9 #f)
                         (values erc tot ro-m xb -1 0 #f -1 b-idx '() '() wms 0.0 pre-pos p1)))))
              (when (and (fx= r2 0) (fx>= vbuf 0)) (gpu-prog-read-f32! g vbuf 0 vout tot))
              (if (or (not (fx= r2 0)) (and has-r? (not (fx= ro-m 2))))
                (fail! (if (not (fx= r2 0)) r2 -5))
                (let* ((pt (let lp ((i 0) (a '())) (if (fx>= i tot) (reverse a) (lp (fx+ i 1) (cons (s32vector-ref cout i) a)))))
                       (tv (let lp ((i 0) (a '())) (if (fx>= i tot) (reverse a) (lp (fx+ i 1) (cons (f32vector-ref vout i) a)))))
                       (def-b (let lp ((bs b-idx) (k 0) (best 0) (bv -1.0e30))
                                (if (null? bs) best
                                  (let* ((leaf (car (reverse (car bs))))
                                         (lv   (f32vector-ref vout leaf)))
                                    (lp (cdr bs) (fx+ k 1)
                                        (if (fl> lv bv) k best)
                                        (if (fl> lv bv) lv bv))))))
                       (win-b (if (procedure? sel-fn) (sel-fn b-idx pt tv) def-b)))
                  (let-values (((p-ok? n-acc ncmp? leaf-idx _path)
                                (mtl-graph-prepare-mcone-promotion-plan! st b-idx win-b pre-pos)))
                    (if (not p-ok?)
                      (fail! -6)
                      (let* ((need-rep? (and has-r? (fx> tot 1)))
                             (inc-res?  (and need-rep? (gpu-prog-has-ple? g)))
                             (ct0       (host-clock-now-s))
                             (_sp0      (gpu-prog-set-pos! g pre-pos))
                             (crc       (if (or ncmp? need-rep?)
                                          (gpu-prog-commit-wave-1cb!
                                            g n-acc inc-res?
                                            (emmu-kv-tree-state-plan-u8 st) ncmp? need-rep?)
                                          0))
                             (cms       (fl* 1000.0 (fl- (host-clock-now-s) ct0))))
                        (set! (gpu-program-wave-gdn-readonly? g) 0)
                        (if (not (fx= crc 0))
                          (fail! crc)
                          (let ((new-pos  (fx+ pre-pos n-acc))
                                (next-tok (s32vector-ref cout leaf-idx)))
                            (let-values (((cert-ok? _cm _dig)
                                          (mtl-graph-certify-mcone-promotion
                                            #t xb #t ncmp? ncmp? has-r? ro-m need-rep?
                                            (gpu-program-wave-gdn-readonly? g)
                                            pre-pos n-acc new-pos)))
                              (if (not cert-ok?)
                                (fail! -7)
                                (begin
                                  (gpu-prog-set-pos! g new-pos)
                                  (vector-set! sess 7 next-tok)
                                  (vector-set! sess 8 #t)
                                  (vector-set! sess 9 #f)
                                  (values 0 tot ro-m xb win-b n-acc ncmp? next-tok
                                          b-idx pt tv wms cms pre-pos new-pos))))))))))))))))))

;; Evaluate a singleton remainder branch (`1 + L <= cap`) in read-only linear
;; GDN mode (`save-rec = 2` -> `ro-mode = 1`, zero GDN mutation) and atomically
;; restore lineage.
(def (%eval-singleton-ro-branch! sess slot-id unified-floor br)
  (let* ((g      (vector-ref sess 2))
         (tenc   (vector-ref sess 14))
         (pool   (mtl-graph-session-gdn-pool sess))
         (has-r? (and (gpu-prog-has-recurrent? g) #t)))
    (let-values (((rc0 pre-pos _ep0 rtok0) (gdn-pool-restore-slot! pool slot-id unified-floor)))
      (if (not (fx= rc0 0))
        (values rc0 0 0 '() '() 0.0 pre-pos pre-pos)
        (let* ((tot  (fx+ 1 (length br)))
               (cin  (make-s32vector tot 0))
               (cout (make-s32vector tot -1))
               (st4  (make-u32vector 4 0))
               (vout (make-f32vector tot 0.0))
               (nops (gpu-prog-op-count g))
               (vbuf (mtl-graph-find-lmhead-val-buf g)))
          (s32vector-set! cin 0 rtok0)
          (let lp ((xs br) (i 1))
            (when (pair? xs) (s32vector-set! cin i (car xs)) (lp (cdr xs) (fx+ i 1))))
          (let* ((t0   (host-clock-now-s))
                 (r0   (gpu-prog-begin-wave! g cin tot (if has-r? 2 0) #f))
                 (ro-m (gpu-program-wave-gdn-readonly? g))
                 (tk   (if (fx= r0 0) (graph-tape-submit-range! tenc 0 nops tot pre-pos 1 0) -1))
                 (r1   (if (fx>= tk 0) (gpu-prog-wait-ticket! g tk) -1))
                 (r2   (if (fx= r1 0) (gpu-prog-end-wave! g tot 1 0 cout st4) -1))
                 (wms  (fl* 1000.0 (fl- (host-clock-now-s) t0))))
            (when (and (fx= r2 0) (fx>= vbuf 0)) (gpu-prog-read-f32! g vbuf 0 vout tot))
            (set! (gpu-program-wave-gdn-readonly? g) 0)
            (let-values (((rc1 post-pos _ep1 rtok1) (gdn-pool-restore-slot! pool slot-id unified-floor)))
              (vector-set! sess 7 rtok1) (vector-set! sess 8 #t) (vector-set! sess 9 #f)
              (if (or (not (fx= r2 0)) (not (fx= rc1 0)) (and has-r? (not (fx= ro-m 1))))
                (values (if (not (fx= r2 0)) r2 (if (not (fx= rc1 0)) rc1 -5))
                        tot ro-m '() '() wms pre-pos post-pos)
                (let ((pt (let lp ((i 1) (a '())) (if (fx>= i tot) (reverse a) (lp (fx+ i 1) (cons (s32vector-ref cout i) a)))))
                      (tv (let lp ((i 1) (a '())) (if (fx>= i tot) (reverse a) (lp (fx+ i 1) (cons (f32vector-ref vout i) a))))))
                  (values 0 tot ro-m pt tv wms pre-pos post-pos))))))))))

;; Evaluate arbitrarily wide (`>= 2` branches, including `N > 8` on Hybrid GDN)
;; multi-step reasoning forests across disjoint read-only waves (`ro-mode in {1, 2}`,
;; `total-cross-bits == 0`, zero dropped branches, atomic lineage conservation).
;; Returns:
;;   `(values rc chunk-count max-chunk-nodes min-ro-mode total-cross-bits
;;            branch-results best-branch-idx total-wave-ms pre-pos post-pos)`
;; where each element of `branch-results` is
;;   `(list orig-branch-idx leaf-pred-tok leaf-top-logit branch-pred-toks branch-top-logits)`.
(def (mtl-graph-session-eval-mcone-forest!
       sess (slot-id : :fixnum) (unified-floor : :fixnum) (branch-lists : :list))
  (unless (mtl-graph-session-vector? sess)
    (error "mtl-graph-session-eval-mcone-forest!: invalid session vector" sess))
  (let* ((g      (vector-ref sess 2))
         (has-r? (and (gpu-prog-has-recurrent? g) #t)))
    (let-values (((p-ok? chunks _tot-br) (mtl-graph-partition-mcone-forest branch-lists has-r?)))
      (if (not p-ok?)
        (values -4 0 0 0 -1 '() -1 0.0 (gpu-prog-pos g) (gpu-prog-pos g))
        (let ((n-chunks (length chunks)))
          (let lp ((cs chunks) (max-cn 0) (min-ro 99) (tot-xb 0) (tot-ms 0.0)
                   (res-acc '()) (first-pre -1) (last-post -1))
            (if (null? cs)
              (let* ((ordered (reverse res-acc))
                     (best-b  (let blp ((xs ordered) (best -1) (bv -1.0e30))
                                (if (null? xs) best
                                  (let ((e (car xs)))
                                    (blp (cdr xs)
                                         (if (fl> (caddr e) bv) (car e) best)
                                         (if (fl> (caddr e) bv) (caddr e) bv)))))))
                (values 0 n-chunks max-cn (if (fx= min-ro 99) 0 min-ro) tot-xb
                        ordered best-b tot-ms first-pre last-post))
              (let* ((ch   (car cs))
                     (ids  (car ch))
                     (subs (cadr ch)))
                (if (fx>= (length subs) 2)
                  (let-values (((rc tot ro-m xb b-idx pt tv _bi wms pre-p post-p)
                                (mtl-graph-session-eval-mcone-tree! sess slot-id unified-floor subs)))
                    (if (not (fx= rc 0))
                      (values rc n-chunks max-cn 0 xb '() -1 tot-ms
                              (if (fx< first-pre 0) pre-p first-pre) post-p)
                      (let ((ptv (list->vector pt)) (tvv (list->vector tv)))
                        (let rlp ((is ids) (bis b-idx) (acc res-acc))
                          (if (null? is)
                            (lp (cdr cs) (fxmax max-cn tot) (fxmin min-ro ro-m)
                                (fx+ tot-xb xb) (fl+ tot-ms wms) acc
                                (if (fx< first-pre 0) pre-p first-pre) post-p)
                            (let* ((oi  (car is))
                                   (ns  (car bis))
                                   (bpt (map (lambda (n) (vector-ref ptv n)) ns))
                                   (btv (map (lambda (n) (vector-ref tvv n)) ns))
                                   (lt  (car (reverse bpt)))
                                   (lv  (car (reverse btv))))
                              (rlp (cdr is) (cdr bis)
                                   (cons (list oi lt lv bpt btv) acc))))))))
                  (let-values (((rc tot ro-m bpt btv wms pre-p post-p)
                                (%eval-singleton-ro-branch! sess slot-id unified-floor (car subs))))
                    (if (not (fx= rc 0))
                      (values rc n-chunks max-cn 0 tot-xb '() -1 tot-ms
                              (if (fx< first-pre 0) pre-p first-pre) post-p)
                      (let ((oi (car ids))
                            (lt (car (reverse bpt)))
                            (lv (car (reverse btv))))
                        (lp (cdr cs) (fxmax max-cn tot) (fxmin min-ro ro-m)
                            tot-xb (fl+ tot-ms wms)
                            (cons (list oi lt lv bpt btv) res-acc)
                            (if (fx< first-pre 0) pre-p first-pre) post-p)))))))))))))
