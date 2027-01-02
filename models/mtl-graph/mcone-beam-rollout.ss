;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/models/mtl-graph/mcone-beam-rollout
;;; Feature:   Wide-Forest Direct `M-Cone` Promotion (Fast-Path Zero-Extra-Forward
;;;            Final-Chunk Single-CB Commit + General-Path Targeted Linear Advance)
;;;            and Multi-Round Certified Beam-Tree Rollout (Scheme-Heavy Search +
;;;            Tier-1 Lean 4 Proof-Frame Digest Chaining + Atomic Lineage Rollback;
;;;            `< 330 LOC`, pure Scheme, zero C/FFI).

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
        "./whitebox-repulsion-session.ss"
        "./mcone-tree-promotion.ss")

(export
  +mcone-beam-round-cert-mask+
  +mcone-beam-genesis-digest+
  mtl-graph-certify-beam-rollout-round
  mtl-graph-session-eval-and-promote-mcone-forest!
  mtl-graph-session-run-mcone-beam-rollout!)

(declare (block) (standard-bindings) (extended-bindings))

(def +mcone-beam-round-cert-mask+ #xFF)
(def +mcone-beam-genesis-digest+  "mcone-beam-genesis-v1")
(def %mcone-beam-round-obl-deps   '(1 2 4 8 16 32 64 128))

;; Discharge all 8 per-round `MconeBeamRollout` obligations in-process through
;; Tier-1 `FormalProofKernelCap.` (`close-pending-mask` + chained `128-bit`
;; `attest-digest`), linking `prev-digest` monotonically across rounds.
;; Returns `(values certified? cert-mask chained-digest)`.
(def (mtl-graph-certify-beam-rollout-round
       (round-idx : :fixnum) (branch-count : :fixnum)
       (max-chunk-nodes : :fixnum) (is-recurrent? : :boolean)
       (cross-bits : :fixnum) (pre-pos : :fixnum)
       (committed-len : :fixnum) (post-pos : :fixnum)
       (post-ro : :fixnum) (selected-branch : :fixnum)
       (prev-digest : :string))
  (let* ((cap   (if is-recurrent? +max-gdn-tree-mcone-width+ +max-mcone-batch-width+))
         (disch (fxior (if (fx>= round-idx 0) 1 0)
                       (if (fx>= branch-count 2) 2 0)
                       (if (and (fx>= max-chunk-nodes 2) (fx<= max-chunk-nodes cap)) 4 0)
                       (if (fx= cross-bits 0) 8 0)
                       (if (fx>= committed-len 2) 16 0)
                       (if (fx= post-pos (fx+ pre-pos committed-len)) 32 0)
                       (if (fx= post-ro 0) 64 0)
                       (if (and (fx>= selected-branch 0)
                                (fx< selected-branch branch-count)
                                (fx> (string-length prev-digest) 0))
                         128 0)))
         (fm    +mcone-beam-round-cert-mask+)
         (pk?   (and (active-formal-proof-kernel-capability) #t))
         (pend  (if pk? (formal-proof-kernel-pending-mask %mcone-beam-round-obl-deps fm) fm))
         (cert  (if pk?
                  (formal-proof-kernel-close-pending-mask fm fm pend disch)
                  (if (fx= (fxand disch pend) pend) fm 0)))
         (ok?   (fx= cert fm))
         (msg   (string-append "beam-round|prev=" prev-digest
                               "|r=" (number->string round-idx)
                               "|pre=" (number->string pre-pos)
                               "|post=" (number->string post-pos)
                               "|sel=" (number->string selected-branch)
                               "|len=" (number->string committed-len)
                               "|cert=" (number->string cert)))
         (dig   (if ok? (if pk? (formal-proof-kernel-attest-digest msg) msg) "")))
    (values ok? cert dig)))

;; Append `(list orig-idx leaf-tok leaf-val bpt btv chunk-idx local-idx)` entries.
(def (%append-chunk-entries ids b-idx tok-ref val-ref ci acc)
  (let lp ((is ids) (bis b-idx) (li 0) (a acc))
    (if (null? is) a
      (let* ((ns  (car bis))
             (bpt (map tok-ref ns))
             (btv (map val-ref ns)))
        (lp (cdr is) (cdr bis) (fx+ li 1)
            (cons (list (car is) (car (reverse bpt)) (car (reverse btv))
                        bpt btv ci li) a))))))

(def (%select-forest-branch ordered sel-fn)
  (let ((def-b (let lp ((xs ordered) (best -1) (bv -1.0e30))
                 (if (null? xs) best
                   (let ((e (car xs)))
                     (lp (cdr xs)
                         (if (fl> (caddr e) bv) (car e) best)
                         (if (fl> (caddr e) bv) (caddr e) bv)))))))
    (if (procedure? sel-fn) (sel-fn ordered) def-b)))

;; Targeted linear GPU advance (`save-rec = 0`, `ro-mode = 0`, `advance-pos = 1`)
;; for a selected earlier-chunk branch after restoring `slot-id`.
(def (%promote-branch-linear-advance! sess slot-id unified-floor br)
  (let* ((g    (vector-ref sess 2))
         (tenc (vector-ref sess 14))
         (pool (mtl-graph-session-gdn-pool sess)))
    (set! (gpu-program-wave-gdn-readonly? g) 0)
    (let-values (((rc0 pre-p _ep0 rtok0) (gdn-pool-restore-slot! pool slot-id unified-floor)))
      (if (not (fx= rc0 0))
        (values rc0 0 -1 0.0 pre-p pre-p)
        (let* ((tot  (fx+ 1 (length br)))
               (cin  (make-s32vector tot 0))
               (cout (make-s32vector tot -1))
               (st4  (make-u32vector 4 0))
               (nops (gpu-prog-op-count g)))
          (s32vector-set! cin 0 rtok0)
          (let lp ((xs br) (i 1))
            (when (pair? xs) (s32vector-set! cin i (car xs)) (lp (cdr xs) (fx+ i 1))))
          (let* ((t0 (host-clock-now-s))
                 (r0 (gpu-prog-begin-wave! g cin tot 0 #f))
                 (tk (if (fx= r0 0) (graph-tape-submit-range! tenc 0 nops tot pre-p 1 0) -1))
                 (r1 (if (fx>= tk 0) (gpu-prog-wait-ticket! g tk) -1))
                 (r2 (if (fx= r1 0) (gpu-prog-end-wave! g tot 1 1 cout st4) -1))
                 (ms (fl* 1000.0 (fl- (host-clock-now-s) t0))))
            (set! (gpu-program-wave-gdn-readonly? g) 0)
            (if (not (fx= r2 0))
              (let-values (((_r p1 _e rt1) (gdn-pool-restore-slot! pool slot-id unified-floor)))
                (vector-set! sess 7 rt1) (vector-set! sess 8 #t) (vector-set! sess 9 #f)
                (values r2 0 -1 ms pre-p p1))
              (let ((ntok (s32vector-ref cout (fx- tot 1))))
                (vector-set! sess 7 ntok) (vector-set! sess 8 #t) (vector-set! sess 9 #f)
                (values 0 tot ntok ms pre-p (gpu-prog-pos g))))))))))

;; Evaluate the final multi-branch chunk with `save-rec = 1`, select across ALL
;; chunks, and commit either via Fast-Path (`0` extra forward waves -> `1CB`) or
;; General-Path (`1` targeted linear advance).
(def (%eval-final-chunk-and-promote!
       sess slot-id unified-floor branch-lists ids subs ci n-ch
       max-cn min-ro tot-xb tot-ms res-acc sel-fn)
  (let* ((g      (vector-ref sess 2))
         (tenc   (vector-ref sess 14))
         (pool   (mtl-graph-session-gdn-pool sess))
         (has-r? (and (gpu-prog-has-recurrent? g) #t))
         (nb     (length branch-lists)))
    (let-values (((rc0 pre-p _ep0 rtok0) (gdn-pool-restore-slot! pool slot-id unified-floor)))
      (if (not (fx= rc0 0))
        (values rc0 n-ch max-cn 0 tot-xb -1 -1 #f 0 0 -1 '() tot-ms 0.0 pre-p pre-p 0 "")
        (let-values (((ok? st tot b-idx xb)
                      (mtl-graph-build-mcone-tree-plan rtok0 subs pre-p (gpu-prog-max-seq g) has-r?)))
          (if (not ok?)
            (values -4 n-ch max-cn 0 xb -1 -1 #f 0 0 -1 '() tot-ms 0.0 pre-p pre-p 0 "")
            (let* ((nops (gpu-prog-op-count g))
                   (vbuf (mtl-graph-find-lmhead-val-buf g))
                   (cout (make-s32vector tot -1))
                   (st4  (make-u32vector 4 0))
                   (vout (make-f32vector tot 0.0))
                   (t0   (host-clock-now-s))
                   (r0   (gpu-prog-begin-wave!
                           g (emmu-kv-tree-state-eff-tokens st) tot
                           (if has-r? 1 0) (emmu-kv-tree-state-plan-u8 st)))
                   (ro-m (gpu-program-wave-gdn-readonly? g))
                   (tk   (if (fx= r0 0) (graph-tape-submit-range! tenc 0 nops tot pre-p 1 0) -1))
                   (r1   (if (fx>= tk 0) (gpu-prog-wait-ticket! g tk) -1))
                   (r2   (if (fx= r1 0) (gpu-prog-end-wave! g tot 1 0 cout st4) -1))
                   (ems  (fl+ tot-ms (fl* 1000.0 (fl- (host-clock-now-s) t0))))
                   (max-n (fxmax max-cn tot))
                   (min-r (fxmin min-ro ro-m))
                   (axb   (fx+ tot-xb xb))
                   (fail! (lambda (erc)
                            (set! (gpu-program-wave-gdn-readonly? g) 0)
                            (let-values (((_r p1 _e rt1) (gdn-pool-restore-slot! pool slot-id unified-floor)))
                              (vector-set! sess 7 rt1) (vector-set! sess 8 #t) (vector-set! sess 9 #f)
                              (values erc n-ch max-n min-r axb -1 -1 #f 0 0 -1 '() ems 0.0 pre-p p1 0 "")))))
              (when (and (fx= r2 0) (fx>= vbuf 0)) (gpu-prog-read-f32! g vbuf 0 vout tot))
              (if (or (not (fx= r2 0)) (and has-r? (not (fx= ro-m 2))))
                (fail! (if (not (fx= r2 0)) r2 -5))
                (let* ((ordered (reverse (%append-chunk-entries
                                           ids b-idx
                                           (lambda (n) (s32vector-ref cout n))
                                           (lambda (n) (f32vector-ref vout n)) ci res-acc)))
                       (sel-b   (%select-forest-branch ordered sel-fn))
                       (hit     (assoc sel-b ordered)))
                  (if (or (not hit) (fx< sel-b 0) (fx>= sel-b nb))
                    (fail! -6)
                    (let ((sel-ch (list-ref hit 5)) (sel-loc (list-ref hit 6)))
                      (if (fx= sel-ch ci)
                        ;; FAST-PATH: 0 extra forward waves -> fused 1CB commit.
                        (let-values (((p2? n-acc ncmp? leaf-idx _path)
                                      (mtl-graph-prepare-mcone-promotion-plan! st b-idx sel-loc pre-p)))
                          (if (not p2?)
                            (fail! -6)
                            (let* ((rep? (and has-r? (fx> tot 1)))
                                   (ct0  (host-clock-now-s))
                                   (_sp0 (gpu-prog-set-pos! g pre-p))
                                   (crc  (if (or ncmp? rep?)
                                           (gpu-prog-commit-wave-1cb!
                                             g n-acc (and rep? (gpu-prog-has-ple? g))
                                             (emmu-kv-tree-state-plan-u8 st) ncmp? rep?)
                                           0))
                                   (cms  (fl* 1000.0 (fl- (host-clock-now-s) ct0))))
                              (set! (gpu-program-wave-gdn-readonly? g) 0)
                              (if (not (fx= crc 0))
                                (fail! crc)
                                (let ((np (fx+ pre-p n-acc)) (nt (s32vector-ref cout leaf-idx)))
                                  (let-values (((cok? cm dig)
                                                (mtl-graph-certify-mcone-promotion
                                                  #t axb #t ncmp? ncmp? has-r? ro-m rep?
                                                  (gpu-program-wave-gdn-readonly? g) pre-p n-acc np)))
                                    (if (not cok?)
                                      (fail! -7)
                                      (begin
                                        (gpu-prog-set-pos! g np)
                                        (vector-set! sess 7 nt) (vector-set! sess 8 #t) (vector-set! sess 9 #f)
                                        (values 0 n-ch max-n min-r axb sel-b sel-ch #t 0
                                                n-acc nt ordered ems cms pre-p np cm dig)))))))))
                        ;; GENERAL-PATH: 1 targeted linear advance on selected earlier-chunk branch.
                        (let-values (((arc clen nt ams ap0 ap1)
                                      (%promote-branch-linear-advance!
                                        sess slot-id unified-floor (list-ref branch-lists sel-b))))
                          (if (not (fx= arc 0))
                            (fail! arc)
                            (let-values (((cok? cm dig)
                                          (mtl-graph-certify-mcone-promotion
                                            #t axb #t #f #f has-r? 2 #t
                                            (gpu-program-wave-gdn-readonly? g) ap0 clen ap1)))
                              (if (not cok?)
                                (fail! -7)
                                (values 0 n-ch max-n min-r axb sel-b sel-ch #f 1
                                        clen nt ordered ems ams ap0 ap1 cm dig)))))))))))))))))

;; Evaluate an arbitrarily wide (`>= 2` branches, including `N > 8` on Hybrid GDN)
;; reasoning forest AND directly promote the selected branch onto live `GDN+KV`.
(def (mtl-graph-session-eval-and-promote-mcone-forest!
       sess (slot-id : :fixnum) (unified-floor : :fixnum) (branch-lists : :list)
       branch-selector-fn: (sel-fn #f))
  (unless (mtl-graph-session-vector? sess)
    (error "mtl-graph-session-eval-and-promote-mcone-forest!: invalid session vector" sess))
  (let* ((g      (vector-ref sess 2))
         (has-r? (and (gpu-prog-has-recurrent? g) #t))
         (nb     (length branch-lists)))
    (let-values (((p-ok? chunks _tot-br) (mtl-graph-partition-mcone-forest branch-lists has-r?)))
      (if (not p-ok?)
        (values -4 0 0 0 -1 -1 -1 #f 0 0 -1 '() 0.0 0.0 (gpu-prog-pos g) (gpu-prog-pos g) 0 "")
        (let ((n-ch (length chunks)))
          (if (fx= n-ch 1)
            (let* ((adp (and (procedure? sel-fn)
                             (lambda (b-idx pt tv)
                               (let ((ptv (list->vector pt)) (tvv (list->vector tv)))
                                 (sel-fn (reverse (%append-chunk-entries
                                                    (let lp ((i 0) (a '())) (if (fx>= i (length b-idx)) (reverse a) (lp (fx+ i 1) (cons i a))))
                                                    b-idx (lambda (n) (vector-ref ptv n)) (lambda (n) (vector-ref tvv n)) 0 '()))))))))
              (let-values (((rc tot ro-m xb sb clen ncmp? nt b-idx pt tv wms cms p0 p1)
                            (mtl-graph-session-eval-and-promote-mcone-tree!
                              sess slot-id unified-floor branch-lists branch-selector-fn: adp)))
                (if (not (fx= rc 0))
                  (values rc 1 tot ro-m xb -1 -1 #f 0 0 -1 '() wms cms p0 p1 0 "")
                  (let* ((ptv (list->vector pt)) (tvv (list->vector tv))
                         (ord (reverse (%append-chunk-entries
                                         (let lp ((i 0) (a '())) (if (fx>= i (length b-idx)) (reverse a) (lp (fx+ i 1) (cons i a))))
                                         b-idx (lambda (n) (vector-ref ptv n)) (lambda (n) (vector-ref tvv n)) 0 '()))))
                    (let-values (((cok? cm dig)
                                  (mtl-graph-certify-mcone-promotion
                                    #t xb #t ncmp? ncmp? has-r? ro-m (and has-r? (fx> tot 1))
                                    (gpu-program-wave-gdn-readonly? g) p0 clen p1)))
                      (values (if cok? 0 -7) 1 tot ro-m xb sb 0 #t 0 clen nt ord wms cms p0 p1 cm dig))))))
            (let lp ((cs chunks) (ci 0) (max-cn 0) (min-ro 99) (tot-xb 0) (tot-ms 0.0) (res-acc '()))
              (let* ((ch (car cs)) (ids (car ch)) (subs (cadr ch)) (last? (null? (cdr cs))))
                (if (and last? (fx>= (length subs) 2))
                  (%eval-final-chunk-and-promote!
                    sess slot-id unified-floor branch-lists ids subs ci n-ch
                    max-cn min-ro tot-xb tot-ms res-acc sel-fn)
                  (let-values (((rc tot ro-m xb b-idx pt tv _bi wms p0 _p1)
                                (if (fx>= (length subs) 2)
                                  (mtl-graph-session-eval-mcone-tree! sess slot-id unified-floor subs)
                                  (let-values (((frc _nc _mc fro _fx fbr _fb fwms fp0 fp1)
                                                (mtl-graph-session-eval-mcone-forest!
                                                  sess slot-id unified-floor (list (car subs) (car subs)))))
                                    (if (not (fx= frc 0))
                                      (values frc 0 0 0 '() '() '() -1 fwms fp0 fp1)
                                      (let ((e0 (car fbr)))
                                        (values 0 (fx+ 1 (length (car subs))) fro 0
                                                (list (let k ((j 1) (a '())) (if (fx> j (length (car subs))) (reverse a) (k (fx+ j 1) (cons j a)))))
                                                (cons -1 (list-ref e0 3)) (cons 0.0 (list-ref e0 4))
                                                0 fwms fp0 fp1)))))))
                    (if (not (fx= rc 0))
                      (values rc n-ch max-cn 0 xb -1 -1 #f 0 0 -1 '() (fl+ tot-ms wms) 0.0 p0 p0 0 "")
                      (let* ((ptv (list->vector pt)) (tvv (list->vector tv))
                             (nacc (%append-chunk-entries ids b-idx (lambda (n) (vector-ref ptv n)) (lambda (n) (vector-ref tvv n)) ci res-acc)))
                        (if (not last?)
                          (lp (cdr cs) (fx+ ci 1) (fxmax max-cn tot) (fxmin min-ro ro-m)
                              (fx+ tot-xb xb) (fl+ tot-ms wms) nacc)
                          (let* ((ord (reverse nacc))
                                 (sb  (%select-forest-branch ord sel-fn))
                                 (hit (assoc sb ord))
                                 (mn  (fxmax max-cn tot))
                                 (mr  (fxmin min-ro ro-m))
                                 (axb (fx+ tot-xb xb))
                                 (ems (fl+ tot-ms wms)))
                            (if (or (not hit) (fx< sb 0) (fx>= sb nb))
                              (values -6 n-ch mn mr axb -1 -1 #f 0 0 -1 '() ems 0.0 p0 p0 0 "")
                              (let-values (((arc clen nt ams ap0 ap1)
                                            (%promote-branch-linear-advance!
                                              sess slot-id unified-floor (list-ref branch-lists sb))))
                                (if (not (fx= arc 0))
                                  (values arc n-ch mn mr axb -1 -1 #f 1 0 -1 '() ems ams ap0 ap1 0 "")
                                  (let-values (((cok? cm dig)
                                                (mtl-graph-certify-mcone-promotion
                                                  #t axb #t #f #f has-r? 2 #t
                                                  (gpu-program-wave-gdn-readonly? g) ap0 clen ap1)))
                                    (values (if cok? 0 -7) n-ch mn mr axb sb (list-ref hit 5) #f 1
                                            clen nt ord ems ams ap0 ap1 cm dig)))))))))))))))))))

;; Multi-round iterative certified `M-Cone` beam-tree rollout with lineage slot
;; refresh, Lean 4 `128-bit` digest chaining, and atomic fail-closed rollback.
(def (mtl-graph-session-run-mcone-beam-rollout!
       sess (init-slot-id : :fixnum) (unified-floor : :fixnum) (round-specs : :list)
       genesis-digest: (gen-dig : :string := +mcone-beam-genesis-digest+))
  (unless (mtl-graph-session-vector? sess)
    (error "mtl-graph-session-run-mcone-beam-rollout!: invalid session vector" sess))
  (if (not (pair? round-specs))
    (values -4 0 0 (gpu-prog-pos (vector-ref sess 2)) (gpu-prog-pos (vector-ref sess 2)) 0 -1 #f '() '() 0.0)
    (let* ((g      (vector-ref sess 2))
           (pool   (mtl-graph-session-gdn-pool sess))
           (has-r? (and (gpu-prog-has-recurrent? g) #t))
           (t-all0 (host-clock-now-s)))
      (let-values (((rc0 sp _ep0 _rt0) (gdn-pool-restore-slot! pool init-slot-id unified-floor)))
        (if (not (fx= rc0 0))
          (values rc0 0 0 sp sp 0 -1 #f '() '() 0.0)
          (let lp ((rs round-specs) (ri 0) (cslot init-slot-id) (lpos sp)
                   (tcomm 0) (ltok (vector-ref sess 7)) (pdig gen-dig) (digs '()) (tel '()))
            (if (null? rs)
              (values 0 ri ri sp lpos tcomm ltok #f (reverse digs) (reverse tel)
                      (fl* 1000.0 (fl- (host-clock-now-s) t-all0)))
              (let* ((spec   (car rs))
                     (blists (if (pair? spec) (car spec) '()))
                     (sel-x  (if (pair? spec) (cdr spec) #f))
                     (sel-fn (cond ((procedure? sel-x) sel-x)
                                   ((fixnum? sel-x) (lambda (_ord) sel-x))
                                   (else #f)))
                     (rollback!
                       (lambda (erc)
                         (set! (gpu-program-wave-gdn-readonly? g) 0)
                         (let-values (((_rr rbp _ep rt) (gdn-pool-restore-slot! pool cslot unified-floor)))
                           (vector-set! sess 7 rt) (vector-set! sess 8 #t) (vector-set! sess 9 #f)
                           (values erc ri ri sp rbp tcomm rt #t (reverse digs) (reverse tel)
                                   (fl* 1000.0 (fl- (host-clock-now-s) t-all0)))))))
                (let-values (((rc n-ch max-cn min-ro tot-xb sb sch fp? ex-fw
                                  clen ntok _ord ems pms p0 p1 _cm _pd)
                              (mtl-graph-session-eval-and-promote-mcone-forest!
                                sess cslot unified-floor blists branch-selector-fn: sel-fn)))
                  (if (not (fx= rc 0))
                    (rollback! rc)
                    (let-values (((rcert? rcm rdig)
                                  (mtl-graph-certify-beam-rollout-round
                                    ri (length blists) max-cn has-r? tot-xb p0 clen p1
                                    (gpu-program-wave-gdn-readonly? g) sb pdig)))
                      (if (not rcert?)
                        (rollback! -7)
                        (let* ((more? (pair? (cdr rs)))
                               (nslot (if more?
                                        (mtl-graph-session-snapshot-slot! sess cslot (fx+ ri 2))
                                        cslot)))
                          (if (and more? (fx< nslot 0))
                            (rollback! -8)
                            (let ((rec (hash ("round" ri) ("branch_count" (length blists))
                                             ("chunk_count" n-ch) ("max_chunk_nodes" max-cn)
                                             ("min_gdn_ro_mode" min-ro) ("selected_branch_index" sb)
                                             ("selected_chunk_index" sch) ("fast_path" fp?)
                                             ("extra_forward_waves" ex-fw) ("committed_len" clen)
                                             ("next_token" ntok) ("pre_pos" p0) ("post_pos" p1)
                                             ("eval_ms" ems) ("promote_ms" pms)
                                             ("cert_mask" rcm) ("digest" rdig))))
                              (lp (cdr rs) (fx+ ri 1) nslot p1 (fx+ tcomm clen) ntok rdig
                                  (cons rdig digs) (cons rec tel)))))))))))))))))
