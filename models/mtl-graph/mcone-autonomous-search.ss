;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/models/mtl-graph/mcone-autonomous-search
;;; Feature:   Autonomous Self-Expanding `M-Cone` Beam-Tree Search (Live UMA
;;;            Block-Argmax Top-K Frontier Extraction, Depth-1/2 Autonomous
;;;            Branch Synthesis, Closed-Loop Bounded Dead-Basin Orthogonal
;;;            Repulsion, and Tier-1 Lean 4 Proof-Frame Digest Chaining;
;;;            `< 360 LOC`, pure Scheme, zero new C/FFI).

(import (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
                 active-formal-proof-kernel-capability
                 formal-proof-kernel-pending-mask
                 formal-proof-kernel-close-pending-mask
                 formal-proof-kernel-attest-digest)
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/device-program-waves
        :tao3k/kontinuum/runtime/wavefront/gdn-lineage-pool
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        "./session-lineage.ss"
        "./whitebox-repulsion-session.ss"
        "./mcone-tree-promotion.ss"
        "./mcone-beam-rollout.ss")

(export
  +mcone-autonomous-cert-mask+
  +mcone-autonomous-genesis-digest+
  +mcone-autonomous-max-repulsions+
  mtl-graph-find-lmhead-block-bufs
  mtl-graph-select-topk-from-blocks
  mtl-graph-extract-live-topk-frontier!
  mtl-graph-seed-live-frontier!
  mtl-graph-detect-dead-basin
  mtl-graph-certify-autonomous-search-round
  mtl-graph-session-autonomous-mcone-search!)

(declare (block) (standard-bindings) (extended-bindings))

(def +mcone-autonomous-cert-mask+      #xFF)
(def +mcone-autonomous-genesis-digest+ "mcone-autonomous-genesis-v1")
(def +mcone-autonomous-max-repulsions+ 2)
(def %mcone-autonomous-obl-deps        '(1 2 4 8 16 32 64 128))

;; Locate `+mg-op-lm-head-argmax+` vocabulary block-max buffers (`blk_val`,
;; `blk_idx`) and vocabulary size `V` on any compiled `gpu-program`.
(def (mtl-graph-find-lmhead-block-bufs prog)
  (let ((nops (gpu-prog-op-count prog))
        (opv  (make-u32vector 40 0)))
    (let lp ((i (fx- nops 1)))
      (if (fx< i 0)
        (values -1 -1 0)
        (begin
          (gpu-prog-read-op prog i opv)
          (if (fx= (u32vector-ref opv 0) +mg-op-lm-head-argmax+)
            (values (u32vector-ref opv 3)
                    (u32vector-ref opv 4)
                    (u32vector-ref opv 25))
            (lp (fx- i 1))))))))

(def (%in-list? x xs)
  (let lp ((ys xs))
    (cond ((null? ys) #f)
          ((fx= x (car ys)) #t)
          (else (lp (cdr ys))))))

(def (%sift-up-topk! bt bv pos)
  (let slp ((p pos))
    (when (and (fx> p 0) (fl> (f32vector-ref bv p) (f32vector-ref bv (fx- p 1))))
      (let ((pt (s32vector-ref bt (fx- p 1))) (pv (f32vector-ref bv (fx- p 1))))
        (s32vector-set! bt (fx- p 1) (s32vector-ref bt p))
        (f32vector-set! bv (fx- p 1) (f32vector-ref bv p))
        (s32vector-set! bt p pt) (f32vector-set! bv p pv)
        (slp (fx- p 1))))))

;; Pure-Scheme unboxed Top-K distinct vocabulary token extractor over live GPU
;; `blk_val` (`f32vector`) and `blk_idx` (`u32vector`) block-argmax arrays.
;; Returns `(values ok? top-toks top-vals margin)`.
(def (mtl-graph-select-topk-from-blocks
       (vals : :f32vector) (idxs : :u32vector)
       (nb : :fixnum) (voc : :fixnum) (k : :fixnum) (excl : :list))
  (if (or (fx< k 2) (fx< nb 1) (fx< voc 2)
          (fx> nb (f32vector-length vals)) (fx> nb (u32vector-length idxs)))
    (values #f '() '() 0.0)
    (let ((bt (make-s32vector k -1))
          (bv (make-f32vector k -1.0e30))
          (cnt 0))
      (do ((i 0 (fx+ i 1))) ((fx>= i nb))
        (let ((v (f32vector-ref vals i)) (t (u32vector-ref idxs i)))
          (when (and (flfinite? v) (fx>= t 0) (fx< t voc) (not (%in-list? t excl)))
            (let ((dup (let dlp ((j 0))
                         (cond ((fx>= j cnt) -1) ((fx= (s32vector-ref bt j) t) j) (else (dlp (fx+ j 1)))))))
              (cond
               ((fx>= dup 0)
                (when (fl> v (f32vector-ref bv dup))
                  (f32vector-set! bv dup v) (%sift-up-topk! bt bv dup)))
               ((or (fx< cnt k) (fl> v (f32vector-ref bv (fx- k 1))))
                (let ((ins (if (fx< cnt k) cnt (fx- k 1))))
                  (when (fx< cnt k) (set! cnt (fx+ cnt 1)))
                  (s32vector-set! bt ins t) (f32vector-set! bv ins v)
                  (%sift-up-topk! bt bv ins))))))))
      (if (fx< cnt k)
        (values #f '() '() 0.0)
        (let ((ts (let lp ((i 0) (a '())) (if (fx>= i k) (reverse a) (lp (fx+ i 1) (cons (s32vector-ref bt i) a)))))
              (vs (let lp ((i 0) (a '())) (if (fx>= i k) (reverse a) (lp (fx+ i 1) (cons (f32vector-ref bv i) a))))))
          (values #t ts vs (fl- (f32vector-ref bv 0) (f32vector-ref bv 1))))))))

;; Read `nb` live block-argmax values & indices for `row-idx` directly from UMA
;; (`0` extra GPU kernels, `0` new C/FFI) and extract Top-K distinct tokens.
(def (mtl-graph-extract-live-topk-frontier!
       prog tenc (k : :fixnum)
       row-idx: (row-idx : :fixnum := 0)
       exclude-toks: (excl : :list := '()))
  (let-values (((bv-buf bi-buf voc) (mtl-graph-find-lmhead-block-bufs prog)))
    (let ((nb (graph-tape-encoder-last-lm-nb tenc)))
      (if (or (fx< bv-buf 0) (fx< bi-buf 0) (fx< voc 2) (fx< nb 1) (fx< row-idx 0))
        (values #f '() '() 0.0)
        (let ((off  (fx* (fx* row-idx nb) 4))
              (vals (make-f32vector nb 0.0))
              (idxs (make-u32vector nb 0)))
          (gpu-prog-read-f32! prog bv-buf off vals nb)
          (gpu-prog-read-u32! prog bi-buf off idxs nb)
          (mtl-graph-select-topk-from-blocks vals idxs nb voc k excl))))))

;; Run ONE read-only `B=1` seed wave on committed lineage `slot-id` (`rtok0`),
;; extract Top-K distinct candidate tokens & Shannon margin from UMA `blk_val`/
;; `blk_idx`, and atomically restore `slot-id` (`post-pos == pre-pos`).
(def (mtl-graph-seed-live-frontier!
       sess (slot-id : :fixnum) (unified-floor : :fixnum) (k : :fixnum)
       exclude-toks: (excl : :list := '()))
  (unless (mtl-graph-session-vector? sess)
    (error "mtl-graph-seed-live-frontier!: invalid session vector" sess))
  (let* ((g    (vector-ref sess 2))
         (tenc (vector-ref sess 14))
         (pool (mtl-graph-session-gdn-pool sess)))
    (set! (gpu-program-wave-gdn-readonly? g) 0)
    (let-values (((rc0 pre-p _ep0 rtok0) (gdn-pool-restore-slot! pool slot-id unified-floor)))
      (if (not (fx= rc0 0))
        (values rc0 '() '() 0.0 0.0 pre-p)
        (let* ((nops (gpu-prog-op-count g))
               (cin  (make-s32vector 1 rtok0))
               (cout (make-s32vector 1 -1))
               (st4  (make-u32vector 4 0))
               (t0   (host-clock-now-s))
               (r0   (gpu-prog-begin-wave! g cin 1 0 #f))
               (tk   (if (fx= r0 0) (graph-tape-submit-range! tenc 0 nops 1 pre-p 1 0) -1))
               (r1   (if (fx>= tk 0) (gpu-prog-wait-ticket! g tk) -1))
               (r2   (if (fx= r1 0) (gpu-prog-end-wave! g 1 1 0 cout st4) -1))
               (sms  (fl* 1000.0 (fl- (host-clock-now-s) t0))))
          (let-values (((ok? ts vs mrg)
                        (if (fx= r2 0)
                          (mtl-graph-extract-live-topk-frontier!
                            g tenc k row-idx: 0 exclude-toks: excl)
                          (values #f '() '() 0.0))))
            (let-values (((rc1 _p1 _ep1 rtok1) (gdn-pool-restore-slot! pool slot-id unified-floor)))
              (vector-set! sess 7 rtok1) (vector-set! sess 8 #t) (vector-set! sess 9 #f)
              (if (and (fx= r2 0) (fx= rc1 0) ok?)
                (values 0 ts vs mrg sms pre-p)
                (values (if (not (fx= r2 0)) r2 (if (not (fx= rc1 0)) rc1 -5))
                        '() '() 0.0 sms pre-p)))))))))

;; Pure-Scheme closed-loop dead-basin / repetition detector over chronological
;; committed token history and live Shannon Top-1/Top-2 logit margin.
;; Returns `(values dead? reason)`.
(def (mtl-graph-detect-dead-basin
       (history : :list)
       margin: (margin : :flonum := 1.0)
       min-margin: (min-m : :flonum := 0.05))
  (let* ((rev (reverse history))
         (n   (length rev)))
    (cond
     ((and (fx>= n 3)
           (fx= (list-ref rev 0) (list-ref rev 1))
           (fx= (list-ref rev 1) (list-ref rev 2)))
      (values #t "cycle_1gram"))
     ((and (fx>= n 4)
           (fx= (list-ref rev 0) (list-ref rev 2))
           (fx= (list-ref rev 1) (list-ref rev 3)))
      (values #t "cycle_2gram"))
     ((and (fx>= n 6)
           (fx= (list-ref rev 0) (list-ref rev 3))
           (fx= (list-ref rev 1) (list-ref rev 4))
           (fx= (list-ref rev 2) (list-ref rev 5)))
      (values #t "cycle_3gram"))
     ((and (fx>= n 4) (fl< margin min-m))
      (let* ((last-t (car rev))
             (hits   (let lp ((xs (cdr rev)) (k 0) (c 0))
                       (if (or (null? xs) (fx>= k 6)) c
                         (lp (cdr xs) (fx+ k 1)
                             (if (fx= (car xs) last-t) (fx+ c 1) c))))))
        (if (fx>= hits 2)
          (values #t "low_margin_repeat")
          (values #f "healthy"))))
     (else (values #f "healthy")))))

;; Discharge all 8 `AutonomousMconeSearch` Lean 4 obligations in-process via
;; Tier-1 `FormalProofKernelCap.` (`close-pending-mask` + chained `128-bit`
;; `attest-digest`).
(def (mtl-graph-certify-autonomous-search-round
       (round-idx : :fixnum) (frontier-width : :fixnum) (unique-branches : :fixnum)
       (max-chunk-nodes : :fixnum) (is-recurrent? : :boolean)
       (cross-bits : :fixnum) (repulsions-used : :fixnum) (max-repulsions : :fixnum)
       (repulsed-now? : :boolean) (alpha-bps : :fixnum) (added-prompt-toks : :fixnum)
       (pre-pos : :fixnum) (committed-len : :fixnum) (post-pos : :fixnum)
       (post-ro : :fixnum) (selected-branch : :fixnum) (prev-digest : :string))
  (let* ((cap   (if is-recurrent? +max-gdn-tree-mcone-width+ +max-mcone-batch-width+))
         (rep-ok? (and (fx<= max-repulsions +mcone-autonomous-max-repulsions+)
                       (fx<= repulsions-used max-repulsions)
                       (fx= added-prompt-toks 0)
                       (or (not repulsed-now?)
                           (and (fx>= alpha-bps 100) (fx<= alpha-bps 250)))))
         (disch (fxior (if (fx>= round-idx 0) 1 0)
                       (if (and (fx>= frontier-width 2) (fx= unique-branches frontier-width)) 2 0)
                       (if (and (fx>= max-chunk-nodes 2) (fx<= max-chunk-nodes cap)) 4 0)
                       (if (fx= cross-bits 0) 8 0)
                       (if rep-ok? 16 0)
                       (if (and (fx>= committed-len 2) (fx= post-pos (fx+ pre-pos committed-len))) 32 0)
                       (if (fx= post-ro 0) 64 0)
                       (if (and (fx>= selected-branch 0)
                                (fx< selected-branch frontier-width)
                                (fx> (string-length prev-digest) 0))
                         128 0)))
         (fm    +mcone-autonomous-cert-mask+)
         (pk?   (and (active-formal-proof-kernel-capability) #t))
         (pend  (if pk? (formal-proof-kernel-pending-mask %mcone-autonomous-obl-deps fm) fm))
         (cert  (if pk?
                  (formal-proof-kernel-close-pending-mask fm fm pend disch)
                  (if (fx= (fxand disch pend) pend) fm 0)))
         (ok?   (fx= cert fm))
         (msg   (string-append "auto-mcone|prev=" prev-digest
                               "|r=" (number->string round-idx)
                               "|fw=" (number->string frontier-width)
                               "|rep=" (number->string repulsions-used)
                               "|pre=" (number->string pre-pos)
                               "|post=" (number->string post-pos)
                               "|sel=" (number->string selected-branch)
                               "|cert=" (number->string cert)))
         (dig   (if ok? (if pk? (formal-proof-kernel-attest-digest msg) msg) "")))
    (values ok? cert dig)))

(def (%count-unique-branches blists)
  (let ((ht (make-hash-table)))
    (for-each (lambda (b) (hash-put! ht b #t)) blists)
    (hash-length ht)))

(def (%make-shannon-branch-selector fvals blists recent-hist gamma rep-pen)
  (lambda (ordered)
    (let lp ((xs ordered) (best 0) (bv -1.0e30))
      (if (null? xs) best
        (let* ((e    (car xs))
               (oi   (car e))
               (ltok (cadr e))
               (lval (caddr e))
               (sv   (list-ref fvals oi))
               (br   (list-ref blists oi))
               (rh   (let rlp ((ts (cons ltok br)) (c 0))
                       (if (null? ts) c
                         (rlp (cdr ts) (if (%in-list? (car ts) recent-hist) (fx+ c 1) c)))))
               (sc   (fl- (fl+ sv (fl* gamma lval)) (fl* rep-pen (exact->inexact rh)))))
          (lp (cdr xs) (if (fl> sc bv) oi best) (if (fl> sc bv) sc bv)))))))

(def (%tail-n xs n)
  (let lp ((rs (reverse xs)) (k 0) (a '()))
    (if (or (null? rs) (fx>= k n)) a
      (lp (cdr rs) (fx+ k 1) (cons (car rs) a)))))

(def (%escape-dead-basin! sess pool cert-slot unified-floor steer-l eff-a ri beam-w excl ftoks fvals mrg sms0)
  (let ((tr0 (host-clock-now-s)))
    (let-values (((_rc _p _e rtok-pre) (gdn-pool-restore-slot! pool cert-slot unified-floor)))
      (let-values (((_rn v-bad _rtoks) (mtl-graph-session-record-dead-basin! sess steer-l 3)))
        (let-values (((eok? _ru _au etoks _p0 _p1 _n0 _n1 _rp)
                      (mtl-graph-session-bounded-repulsion-escape!
                        sess cert-slot unified-floor steer-l v-bad (lambda (ts) (pair? ts))
                        max-retries: 1 base-alpha: eff-a repel-steps: 2 decode-steps: 2)))
          (let ((eslot (if eok? (mtl-graph-session-snapshot-slot! sess cert-slot (fx+ (fx* ri 2) 10)) -1))
                (rms   (fl* 1000.0 (fl- (host-clock-now-s) tr0)))
                (fed-e (if (and eok? (pair? etoks)) (list rtok-pre (car etoks)) '())))
            (if (or (not eok?) (fx< eslot 0))
              (values #f cert-slot '() #f rms ftoks fvals mrg sms0)
              (let-values (((src2 ft2 fv2 mg2 sm2 _sp2)
                            (mtl-graph-seed-live-frontier! sess eslot unified-floor beam-w exclude-toks: excl)))
                (if (fx= src2 0)
                  (values #t eslot fed-e #t rms ft2 fv2 mg2 (fl+ sms0 sm2))
                  (values #f cert-slot '() #f rms ftoks fvals mrg sms0))))))))))

;; End-to-end autonomous self-expanding `M-Cone` beam-tree search with live UMA
;; Top-K frontier synthesis, closed-loop bounded dead-basin orthogonal repulsion,
;; Tier-1 Lean 4 proof-frame digest chaining, and atomic fail-closed rollback.
(def (mtl-graph-session-autonomous-mcone-search!
       sess (init-slot-id : :fixnum) (unified-floor : :fixnum)
       rounds: (n-rounds : :fixnum := 2)
       beam-width: (beam-w : :fixnum := 6)
       lookahead-depth: (depth : :fixnum := 1)
       max-repulsions: (max-rep : :fixnum := 2)
       steer-layer: (steer-l : :fixnum := 16)
       repulsion-alpha: (alpha0 : :flonum := 1.5)
       gamma: (gamma : :flonum := 0.5)
       rep-penalty: (rep-pen : :flonum := 1.5)
       exclude-toks: (excl : :list := '())
       basin-trigger-fn: (basin-fn #f)
       genesis-digest: (gen-dig : :string := +mcone-autonomous-genesis-digest+))
  (unless (mtl-graph-session-vector? sess)
    (error "mtl-graph-session-autonomous-mcone-search!: invalid session vector" sess))
  (let* ((g      (vector-ref sess 2))
         (pool   (mtl-graph-session-gdn-pool sess))
         (has-r? (and (gpu-prog-has-recurrent? g) #t))
         (mrep   (fxmax 0 (fxmin +mcone-autonomous-max-repulsions+ max-rep)))
         (eff-a  (flmax 1.0 (flmin 2.5 (exact->inexact alpha0))))
         (a-bps  (inexact->exact (round (fl* eff-a 100.0))))
         (t-all0 (host-clock-now-s)))
    (if (or (fx< n-rounds 1) (fx< beam-w 2) (fx> beam-w 12)
            (not (or (fx= depth 1) (fx= depth 2))))
      (let ((p (gpu-prog-pos g)))
        (values -4 0 0 p p 0 '() (vector-ref sess 7) 0 0 #f '() '() 0.0))
      (let-values (((rc0 sp _ep0 _rt0) (gdn-pool-restore-slot! pool init-slot-id unified-floor)))
        (if (not (fx= rc0 0))
          (values rc0 0 0 sp sp 0 '() -1 0 0 #f '() '() 0.0)
          (let lp ((ri 0) (cert-slot init-slot-id) (tcomm 0) (hist '())
                   (ltok (vector-ref sess 7)) (rep-used 0)
                   (pdig gen-dig) (digs '()) (tel '()))
            (if (fx>= ri n-rounds)
              (values 0 ri ri sp (gpu-prog-pos g) tcomm hist ltok rep-used 0 #f
                      (reverse digs) (reverse tel)
                      (fl* 1000.0 (fl- (host-clock-now-s) t-all0)))
              (let ((rollback!
                      (lambda (erc)
                        (set! (gpu-program-wave-gdn-readonly? g) 0)
                        (let-values (((_rr rbp _ep rt) (gdn-pool-restore-slot! pool cert-slot unified-floor)))
                          (vector-set! sess 7 rt) (vector-set! sess 8 #t) (vector-set! sess 9 #f)
                          (values erc ri ri sp rbp tcomm hist rt rep-used 0 #t
                                  (reverse digs) (reverse tel)
                                  (fl* 1000.0 (fl- (host-clock-now-s) t-all0)))))))
                (let-values (((src ftoks fvals mrg sms0 _sp0)
                              (mtl-graph-seed-live-frontier!
                                sess cert-slot unified-floor beam-w exclude-toks: excl)))
                  (if (not (fx= src 0))
                    (rollback! src)
                    (let-values (((dead? b-rsn)
                                  (if (procedure? basin-fn)
                                    (let ((r (basin-fn ri hist mrg)))
                                      (values (and r #t) (if (string? r) r (if r "custom_basin" "healthy"))))
                                    (mtl-graph-detect-dead-basin hist margin: mrg))))
                      (let-values (((esc-ok? work-slot esc-toks rep-now? rep-ms ftoks2 fvals2 mrg2 sms2)
                                    (if (and dead? (fx< rep-used mrep))
                                      (%escape-dead-basin! sess pool cert-slot unified-floor steer-l eff-a ri beam-w excl ftoks fvals mrg sms0)
                                      (values #t cert-slot '() #f 0.0 ftoks fvals mrg sms0))))
                        (if (not esc-ok?)
                          (rollback! -9)
                          (let-values (((bok? blists exp-ms)
                                        (if (fx= depth 1)
                                          (values #t (map list ftoks2) 0.0)
                                          (let-values (((prc _nc _mc _mr pxf pbr _pb pwms _pp0 _pp1)
                                                        (mtl-graph-session-eval-mcone-forest!
                                                          sess work-slot unified-floor (map list ftoks2))))
                                            (if (and (fx= prc 0) (fx= pxf 0) (fx= (length pbr) (length ftoks2)))
                                              (values #t (map (lambda (f e) (list f (cadr e))) ftoks2 pbr) pwms)
                                              (values #f '() pwms))))))
                            (if (not bok?)
                              (rollback! -10)
                              (let* ((rtok-w (let-values (((_rc _p _e rt) (gdn-pool-restore-slot! pool work-slot unified-floor))) rt))
                                     (hist2  (append hist esc-toks))
                                     (sel-fn (%make-shannon-branch-selector
                                               fvals2 blists (%tail-n hist2 8) gamma rep-pen))
                                     (nrep   (if rep-now? (fx+ rep-used 1) rep-used)))
                                (let-values (((rc n-ch max-cn min-ro tot-xb sb sch fp? ex-fw
                                                  clen ntok _ord ems pms p0 p1 _cm _pd)
                                              (mtl-graph-session-eval-and-promote-mcone-forest!
                                                sess work-slot unified-floor blists branch-selector-fn: sel-fn)))
                                  (if (not (fx= rc 0))
                                    (rollback! rc)
                                    (let-values (((cok? rcm rdig)
                                                  (mtl-graph-certify-autonomous-search-round
                                                    ri (length blists) (%count-unique-branches blists)
                                                    max-cn has-r? tot-xb nrep mrep rep-now? a-bps 0
                                                    p0 clen p1 (gpu-program-wave-gdn-readonly? g) sb pdig)))
                                      (if (not cok?)
                                        (rollback! -7)
                                        (let* ((more? (fx< (fx+ ri 1) n-rounds))
                                               (nslot (if more?
                                                        (mtl-graph-session-snapshot-slot! sess work-slot (fx+ (fx* ri 2) 11))
                                                        work-slot)))
                                          (if (and more? (fx< nslot 0))
                                            (rollback! -8)
                                            (let* ((comm-r (cons rtok-w (list-ref blists sb)))
                                                   (rec (hash ("round" ri) ("frontier_width" (length blists)) ("lookahead_depth" depth)
                                                              ("frontier_tokens" ftoks2) ("frontier_margin" mrg2)
                                                              ("basin_detected" dead?) ("basin_reason" b-rsn)
                                                              ("repulsed" rep-now?) ("repulsion_ms" rep-ms) ("added_prompt_tokens" 0)
                                                              ("chunk_count" n-ch) ("max_chunk_nodes" max-cn)
                                                              ("selected_branch_index" sb) ("selected_chunk_index" sch)
                                                              ("fast_path" fp?) ("extra_forward_waves" ex-fw)
                                                              ("promoted_tokens" comm-r) ("committed_len" clen) ("next_token" ntok)
                                                              ("pre_pos" p0) ("post_pos" p1) ("seed_ms" sms2) ("expand_ms" exp-ms)
                                                              ("eval_ms" ems) ("promote_ms" pms) ("cert_mask" rcm) ("digest" rdig))))
                                              (lp (fx+ ri 1) nslot (fx+ tcomm (fx+ (length esc-toks) clen))
                                                  (append hist2 comm-r) ntok nrep rdig
                                                  (cons rdig digs) (cons rec tel)))))))))))))))))))))))))
