;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/models/mtl-graph/mcone-zero-seed-frontier
;;; Plane:     Models.MtlGraph (Pure-Scheme Zero-Seed Multi-Root `M-Cone` Forest
;;;            Promotion & Cross-Round Live UMA Frontier Forwarding; `< 340 LOC`,
;;;            zero new C/FFI, native Lean 4 FFI 8-bit proof-frame closure).

(import (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        :tao3k/kontinuum/runtime/emmu-kv/types
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/device-program-waves
        :tao3k/kontinuum/runtime/wavefront/gdn-lineage-pool
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        "./func.ss"
        "./session-lineage.ss"
        "./whitebox-repulsion-session.ss"
        "./mcone-beam-rollout.ss"
        "./mcone-autonomous-search.ss"
        "./mcone-multi-root-plan.ss"
        "./features/mcone/objects.ss")

(export
  +mcone-zero-seed-cert-mask+
  +mcone-zero-seed-genesis-digest+
  mtl-graph-build-multi-root-forest-plan
  mtl-graph-prepare-multi-root-promotion-plan!
  mtl-graph-partition-multi-root-chunks
  mtl-graph-certify-zero-seed-round
  mtl-graph-eval-and-promote-multi-root-forest!
  mtl-graph-session-zero-seed-mcone-search!)

(declare (block) (standard-bindings) (extended-bindings))

(def (%run-multi-root-wave! sess sub-roots pre-pos has-r?)
  (let* ((g    (vector-ref sess 2))
         (tenc (vector-ref sess 14)))
    (let-values (((ok? st nr xb)
                  (mtl-graph-build-multi-root-forest-plan
                    sub-roots pre-pos (gpu-prog-max-seq g) has-r?)))
      (if (not ok?)
        (values -4 #f 0 xb #f #f 0.0)
        (let* ((nops (gpu-prog-op-count g))
               (vbuf (mtl-graph-find-lmhead-val-buf g))
               (cout (make-s32vector nr -1))
               (st4  (make-u32vector 4 0))
               (vout (make-f32vector nr 0.0))
               (t0   (host-clock-now-s))
               (_sp  (gpu-prog-set-pos! g pre-pos))
               (r0   (gpu-prog-begin-wave!
                       g (emmu-kv-tree-state-eff-tokens st) nr
                       (if has-r? 1 0) (emmu-kv-tree-state-plan-u8 st)))
               (ro-m (gpu-program-wave-gdn-readonly? g))
               (tk   (if (fx= r0 0) (graph-tape-submit-range! tenc 0 nops nr pre-pos 1 0) -1))
               (r1   (if (fx>= tk 0) (gpu-prog-wait-ticket! g tk) -1))
               (r2   (if (fx= r1 0) (gpu-prog-end-wave! g nr 1 0 cout st4) -1))
               (wms  (fl* 1000.0 (fl- (host-clock-now-s) t0))))
          (when (and (fx= r2 0) (fx>= vbuf 0)) (gpu-prog-read-f32! g vbuf 0 vout nr))
          (if (or (not (fx= r2 0)) (and has-r? (not (fx= ro-m 2))))
            (values (if (not (fx= r2 0)) r2 -5) st ro-m xb cout vout wms)
            (values 0 st ro-m xb cout vout wms)))))))

(def (%commit-multi-root-1cb! sess st win-local pre-pos has-r? next-tok)
  (let* ((g    (vector-ref sess 2))
         (effn (emmu-kv-tree-state-eff-n st)))
    (let-values (((pok? n-acc ncmp? _path)
                  (mtl-graph-prepare-multi-root-promotion-plan! st win-local pre-pos)))
      (if (not pok?)
        (begin (set! (gpu-program-wave-gdn-readonly? g) 0) (values -6 #f 0.0))
        (let* ((need-rep? (and has-r? (fx> effn 1)))
               (inc-res?  (and need-rep? (gpu-prog-has-ple? g)))
               (ct0       (host-clock-now-s))
               (_sp0      (gpu-prog-set-pos! g pre-pos))
               (crc       (if (or ncmp? need-rep?)
                            (gpu-prog-commit-wave-1cb!
                              g n-acc inc-res? (emmu-kv-tree-state-plan-u8 st) ncmp? need-rep?)
                            0))
               (cms       (fl* 1000.0 (fl- (host-clock-now-s) ct0))))
          (set! (gpu-program-wave-gdn-readonly? g) 0)
          (if (not (fx= crc 0))
            (values crc ncmp? cms)
            (begin
              (gpu-prog-set-pos! g (fx+ pre-pos 1))
              (vector-set! sess 7 next-tok) (vector-set! sess 8 #t) (vector-set! sess 9 #f)
              (values 0 ncmp? cms))))))))

(def (%commit-single-root-advance! sess win-tok pre-pos beam-w excl)
  (let* ((g    (vector-ref sess 2)) (tenc (vector-ref sess 14))
         (nops (gpu-prog-op-count g)) (cin (make-s32vector 1 win-tok))
         (cout (make-s32vector 1 -1)) (st4 (make-u32vector 4 0))
         (t0   (host-clock-now-s)))
    (set! (gpu-program-wave-gdn-readonly? g) 0)
    (gpu-prog-set-pos! g pre-pos)
    (let* ((r0  (gpu-prog-begin-wave! g cin 1 0 #f))
           (tk  (if (fx= r0 0) (graph-tape-submit-range! tenc 0 nops 1 pre-pos 1 0) -1))
           (r1  (if (fx>= tk 0) (gpu-prog-wait-ticket! g tk) -1))
           (r2  (if (fx= r1 0) (gpu-prog-end-wave! g 1 1 1 cout st4) -1))
           (cms (fl* 1000.0 (fl- (host-clock-now-s) t0))))
      (if (not (fx= r2 0))
        (values r2 -1 '() '() 0.0 cms)
        (let ((ntok (s32vector-ref cout 0)))
          (vector-set! sess 7 ntok) (vector-set! sess 8 #t) (vector-set! sess 9 #f)
          (let-values (((fok? nft nfv nmrg)
                        (mtl-graph-extract-live-topk-frontier!
                          g tenc beam-w row-idx: 0 exclude-toks: excl)))
            (values (if fok? 0 -5) ntok nft nfv nmrg cms)))))))

;; Evaluate `K >= 2` competing roots in zero-waste multi-root `is_tree = 1`
;; chunks at `pre-pos`, extract the winning root's live UMA Top-K frontier for
;; `pre-pos + 1` with `0` extra GPU kernels, and commit the winner via `1CB`.
(def (mtl-graph-eval-and-promote-multi-root-forest!
       sess (root-toks : :list) (root-vals : :list) (beam-w : :fixnum)
       recent-hist: (rhist : :list := '())
       gamma: (gamma : :flonum := 0.5)
       rep-penalty: (rpen : :flonum := 1.5)
       exclude-toks: (excl : :list := '()))
  (let* ((g      (vector-ref sess 2)) (tenc (vector-ref sess 14))
         (has-r? (and (gpu-prog-has-recurrent? g) #t))
         (pre-p  (gpu-prog-pos g))
         (vrv    (list->vector root-vals)))
    (let-values (((pok? chunks _tot) (mtl-graph-partition-multi-root-chunks root-toks has-r?)))
      (if (not pok?)
        (values -4 0 0 -1 -1 -1 -1 '() '() 0.0 #f #f 0.0 0.0 pre-p pre-p)
        (let ((nch (length chunks)))
          (let lp ((cs chunks) (ci 0) (max-cr 0) (tot-xb 0) (ems 0.0)
                   (best-sc -1.0e30) (best-gi -1) (best-ci -1) (best-li -1)
                   (best-rtok -1) (best-ntok -1) (best-ft '()) (best-fv '()) (best-mg 0.0)
                   (last-st #f))
            (if (null? cs)
              (if (or (fx< best-gi 0) (null? best-ft))
                (begin (set! (gpu-program-wave-gdn-readonly? g) 0)
                       (values -5 nch max-cr tot-xb -1 -1 -1 '() '() 0.0 #f #f ems 0.0 pre-p pre-p))
                (if (fx= best-ci (fx- nch 1))
                  (let-values (((crc ncmp? pms)
                                (%commit-multi-root-1cb! sess last-st best-li pre-p has-r? best-ntok)))
                    (values crc nch max-cr tot-xb best-gi best-rtok best-ntok
                            best-ft best-fv best-mg #t ncmp? ems pms pre-p (gpu-prog-pos g)))
                  (let-values (((crc ntok2 nft2 nfv2 nmg2 pms)
                                (%commit-single-root-advance! sess best-rtok pre-p beam-w excl)))
                    (values crc nch max-cr tot-xb best-gi best-rtok ntok2
                            nft2 nfv2 nmg2 #f #f ems pms pre-p (gpu-prog-pos g)))))
              (let* ((ch (car cs)) (idxs (car ch)) (rtks (cadr ch)) (nr (length rtks)))
                (let-values (((rc st _ro xb cout vout wms)
                              (%run-multi-root-wave! sess rtks pre-p has-r?)))
                  (if (not (fx= rc 0))
                    (begin (set! (gpu-program-wave-gdn-readonly? g) 0)
                           (values rc nch (fxmax max-cr nr) (fx+ tot-xb (fxmax 0 xb))
                                   -1 -1 -1 '() '() 0.0 #f #f (fl+ ems wms) 0.0 pre-p pre-p))
                    (let* ((cb (let scan ((is idxs) (ts rtks) (li 0) (bs -1.0e30) (bi 0) (bgi 0) (brt 0))
                                 (if (null? is) (vector bs bi bgi brt)
                                   (let* ((gi (car is)) (rt (car ts))
                                          (pt (s32vector-ref cout li)) (pv (f32vector-ref vout li))
                                          (rh (fx+ (if (memv rt rhist) 1 0)
                                                   (if (memv pt rhist) 1 0)))
                                          (sc (fl- (fl+ (vector-ref vrv gi) (fl* gamma pv))
                                                   (fl* rpen (exact->inexact rh)))))
                                     (if (fl> sc bs)
                                       (scan (cdr is) (cdr ts) (fx+ li 1) sc li gi rt)
                                       (scan (cdr is) (cdr ts) (fx+ li 1) bs bi bgi brt))))))
                           (c-sc (vector-ref cb 0)) (c-li (vector-ref cb 1))
                           (c-gi (vector-ref cb 2)) (c-rt (vector-ref cb 3))
                           (c-nt (s32vector-ref cout c-li)) (beat? (fl> c-sc best-sc)))
                      (let-values (((fok? nft nfv nmg)
                                    (if beat?
                                      (mtl-graph-extract-live-topk-frontier!
                                        g tenc beam-w row-idx: c-li exclude-toks: excl)
                                      (values #t best-ft best-fv best-mg))))
                        (if (not fok?)
                          (begin (set! (gpu-program-wave-gdn-readonly? g) 0)
                                 (values -5 nch (fxmax max-cr nr) (fx+ tot-xb xb)
                                         -1 -1 -1 '() '() 0.0 #f #f (fl+ ems wms) 0.0 pre-p pre-p))
                          (lp (cdr cs) (fx+ ci 1) (fxmax max-cr nr) (fx+ tot-xb xb) (fl+ ems wms)
                              (if beat? c-sc best-sc) (if beat? c-gi best-gi)
                              (if beat? ci best-ci) (if beat? c-li best-li)
                              (if beat? c-rt best-rtok) (if beat? c-nt best-ntok)
                              nft nfv nmg st))))))))))))))

;; Zero-seed-wave dead-basin orthogonal repulsion recovery: the escape's final
;; `B = 1` decode step directly populates UMA row 0 (`0` extra seed waves!).
(def (%zero-seed-escape-basin! sess pool cert-slot synced? unified-floor steer-l eff-a ri beam-w excl)
  (let* ((g (vector-ref sess 2)) (tenc (vector-ref sess 14)) (tr0 (host-clock-now-s))
         (snap-src (if (and (not synced?) (fx>= cert-slot 0))
                     (mtl-graph-session-snapshot-slot! sess cert-slot (fx+ (fx* ri 2) 12))
                     cert-slot)))
    (if (fx< snap-src 0)
      (values #f cert-slot '() 0.0 '() '() 0.0)
      (let-values (((_rc _p _e rtok-pre) (gdn-pool-restore-slot! pool snap-src unified-floor)))
        (let-values (((_rn v-bad _rtoks) (mtl-graph-session-record-dead-basin! sess steer-l 3)))
          (let-values (((eok? _ru _au etoks _p0 _p1 _n0 _n1 _rp)
                        (mtl-graph-session-bounded-repulsion-escape!
                          sess snap-src unified-floor steer-l v-bad (lambda (ts) (pair? ts))
                          max-retries: 1 base-alpha: eff-a repel-steps: 2 decode-steps: 2)))
            (let ((eslot (if eok? (mtl-graph-session-snapshot-slot! sess snap-src (fx+ (fx* ri 2) 10)) -1))
                  (rms   (fl* 1000.0 (fl- (host-clock-now-s) tr0)))
                  (fed-e (if (and eok? (pair? etoks)) (list rtok-pre (car etoks)) '())))
              (if (or (not eok?) (fx< eslot 0))
                (values #f snap-src '() rms '() '() 0.0)
                (let-values (((fok? ft2 fv2 mg2)
                              (mtl-graph-extract-live-topk-frontier!
                                g tenc beam-w row-idx: 0 exclude-toks: excl)))
                  (if (and fok? (fx= (car ft2) (vector-ref sess 7)))
                    (values #t eslot fed-e rms ft2 fv2 mg2)
                    (values #f snap-src '() rms '() '() 0.0)))))))))))

;; Cold-snapshot Round-0 bootstrap: 1 seed wave + single-root forest, then
;; forwards winning leaf's live UMA Top-K frontier directly to Round 1.
(def (%run-cold-bootstrap-round! sess work-slot unified-floor beam-w excl has-r?
                                 ri warm? nrep mrep rep-now? a-bps pdig)
  (let ((g (vector-ref sess 2)) (tenc (vector-ref sess 14)))
    (let-values (((src cft _cfv cmg sms _sp0)
                  (mtl-graph-seed-live-frontier!
                    sess work-slot unified-floor beam-w exclude-toks: excl)))
      (if (not (fx= src 0))
        (values src 0 0 0 '() -1 '() '() 0.0 0 "" #f)
        (let* ((blists (map list cft))
               (rt-w   (vector-ref sess 7))
               (avail  (fx- (if has-r? +max-gdn-tree-mcone-width+ +max-mcone-batch-width+) 1)))
          (let-values (((rc nch mcn _mro xb sb _sch fp? _ex
                            clen ntok _ord ems pms p0 p1 _cm _pd)
                        (mtl-graph-session-eval-and-promote-mcone-forest!
                          sess work-slot unified-floor blists)))
            (if (not (fx= rc 0))
              (values rc 0 0 0 '() -1 '() '() 0.0 0 "" #f)
              (let ((loc-leaf (fx+ 1 (if (fx= nch 1) sb (modulo sb avail)))))
                (let-values (((fok? nft nfv nmg)
                              (mtl-graph-extract-live-topk-frontier!
                                g tenc beam-w row-idx: loc-leaf exclude-toks: excl)))
                  (let-values (((cok? rcm rdig)
                                (mtl-graph-certify-zero-seed-round
                                  ri (length cft) (mtl-graph-count-unique-ints cft)
                                  mcn has-r? xb warm? #f 1 0 nrep mrep rep-now? a-bps 0
                                  p0 clen p1 (gpu-program-wave-gdn-readonly? g) sb pdig)))
                    (if (or (not cok?) (not fok?) (not (fx= (car nft) ntok)))
                      (values -7 0 0 0 '() -1 '() '() 0.0 0 "" #f)
                      (let* ((comm-r (cons rt-w (list-ref blists sb)))
                             (rec (hash ("round" ri) ("mode" "cold_bootstrap")
                                        ("root_count" (length cft)) ("seed_waves" 1)
                                        ("frontier_margin" cmg) ("repulsed" rep-now?)
                                        ("added_prompt_tokens" 0) ("chunk_count" nch)
                                        ("max_chunk_roots" mcn) ("selected_index" sb)
                                        ("fast_path" fp?) ("promoted_tokens" comm-r)
                                        ("committed_len" clen) ("next_token" ntok)
                                        ("pre_pos" p0) ("post_pos" p1) ("seed_ms" sms)
                                        ("eval_ms" ems) ("promote_ms" pms)
                                        ("cert_mask" rcm) ("digest" rdig))))
                        (values 0 clen p0 p1 comm-r ntok nft nfv nmg rcm rdig rec)))))))))))))

;; End-to-end Zero-Seed Multi-Root `M-Cone` Search with Cross-Round Live UMA
;; Frontier Forwarding, Closed-Loop Zero-Seed Dead-Basin Repulsion, Tier-1 Lean 4
;; Proof-Frame Digest Chaining, and Atomic Fail-Closed Rollback.
(def (mtl-graph-session-zero-seed-mcone-search!
       sess (init-slot-id : :fixnum) (unified-floor : :fixnum)
       rounds: (n-rounds : :fixnum := 2)
       beam-width: (beam-w : :fixnum := 8)
       max-repulsions: (max-rep : :fixnum := 2)
       steer-layer: (steer-l : :fixnum := 16)
       repulsion-alpha: (alpha0 : :flonum := 1.5)
       gamma: (gamma : :flonum := 0.5)
       rep-penalty: (rpen : :flonum := 1.5)
       exclude-toks: (excl : :list := '())
       warm-row-idx: (warm-row : :fixnum := 0)
       allow-warm-entry?: (allow-warm? : :boolean := #t)
       initial-frontier: (init-front #f)
       lazy-checkpoint?: (lazy-cp? : :boolean := #f)
       prewarm-compaction?: (prewarm? : :boolean := #f)
       basin-trigger-fn: (basin-fn #f)
       genesis-digest: (gen-dig : :string := +mcone-zero-seed-genesis-digest+))
  (unless (mtl-graph-session-vector? sess)
    (error "mtl-graph-session-zero-seed-mcone-search!: invalid session vector" sess))
  (let* ((g (vector-ref sess 2)) (tenc (vector-ref sess 14))
         (pool (mtl-graph-session-gdn-pool sess))
         (has-r? (and (gpu-prog-has-recurrent? g) #t))
         (mrep (fxmax 0 (fxmin +mcone-autonomous-max-repulsions+ max-rep)))
         (eff-a (flmax 1.0 (flmin 2.5 (exact->inexact alpha0))))
         (a-bps (inexact->exact (round (fl* eff-a 100.0))))
         (t-all0 (host-clock-now-s)))
    (if (or (fx< n-rounds 1) (fx< beam-w 2) (fx> beam-w 16))
      (let ((p (gpu-prog-pos g)))
        (values -4 0 0 #f 0 0 0 p p 0 '() (vector-ref sess 7) 0 0 #f '() '() 0.0))
      (begin
        (when prewarm? (mcone-prewarm-compaction-psos! g))
        (let-values (((rc0 sp _ep0 rtok0)
                      (if (fx>= init-slot-id 0)
                        (gdn-pool-restore-slot! pool init-slot-id unified-floor)
                        (values 0 (gpu-prog-pos g) 0 (vector-ref sess 7)))))
          (if (not (fx= rc0 0))
            (values rc0 0 0 #f 0 0 0 sp sp 0 '() -1 0 0 #f '() '() 0.0)
            (let-values (((warm? w-ft w-fv w-mg)
                          (cond
                           ((and (list? init-front) (fx= (length init-front) 3)
                                 (list? (car init-front)) (fx>= (length (car init-front)) beam-w)
                                 (fx= (caar init-front) rtok0))
                            (values #t (car init-front) (cadr init-front) (caddr init-front)))
                           ((and allow-warm? (fx>= warm-row 0))
                            (let-values (((fok? ft fv mg)
                                          (mtl-graph-extract-live-topk-frontier!
                                            g tenc beam-w row-idx: warm-row exclude-toks: excl)))
                              (if (and fok? (pair? ft) (fx= (car ft) rtok0))
                                (values #t ft fv mg)
                                (values #f '() '() 0.0))))
                           (else (values #f '() '() 0.0)))))
              (let lp ((ri 0) (cert-slot init-slot-id) (synced? #t) (cert-tcomm 0) (cert-hist '())
                       (ftoks w-ft) (fvals w-fv) (mrg w-mg)
                       (tot-seeds 0) (fwd-seeds 0) (tcomm 0) (hist '()) (ltok rtok0)
                       (rep-used 0) (pdig gen-dig) (digs '()) (tel '()))
                (if (fx>= ri n-rounds)
                  (values 0 ri ri warm? tot-seeds fwd-seeds 0 sp (gpu-prog-pos g)
                          tcomm hist ltok rep-used 0 #f (reverse digs) (reverse tel)
                          (fl* 1000.0 (fl- (host-clock-now-s) t-all0)))
                  (let ((rollback!
                          (lambda (erc)
                            (set! (gpu-program-wave-gdn-readonly? g) 0)
                            (let-values (((_rr rbp _ep rt)
                                          (if (fx>= cert-slot 0)
                                            (gdn-pool-restore-slot! pool cert-slot unified-floor)
                                            (values 0 (gpu-prog-pos g) 0 (vector-ref sess 7)))))
                              (vector-set! sess 7 rt) (vector-set! sess 8 #t) (vector-set! sess 9 #f)
                              (values erc ri ri warm? tot-seeds fwd-seeds 0 sp rbp cert-tcomm cert-hist rt
                                      rep-used 0 #t (reverse digs) (reverse tel)
                                      (fl* 1000.0 (fl- (host-clock-now-s) t-all0)))))))
                    (let-values (((dead? b-rsn)
                                  (if (procedure? basin-fn)
                                    (let ((r (basin-fn ri hist mrg)))
                                      (values (and r #t) (if (string? r) r (if r "custom_basin" "healthy"))))
                                    (mtl-graph-detect-dead-basin hist margin: mrg))))
                      (let-values (((esc-ok? work-slot work-sync? esc-toks rep-now? rep-ms ft2 fv2 mg2)
                                    (if (and dead? (fx< rep-used mrep) (fx>= cert-slot 0))
                                      (let-values (((ok2 esl fde rms nft nfv nmg)
                                                    (%zero-seed-escape-basin!
                                                      sess pool cert-slot synced? unified-floor steer-l eff-a ri beam-w excl)))
                                        (values ok2 esl ok2 fde ok2 rms nft nfv nmg))
                                      (values #t cert-slot synced? '() #f 0.0 ftoks fvals mrg))))
                        (if (not esc-ok?)
                          (rollback! -9)
                          (let* ((cold-r0? (and (fx= ri 0) (not warm?) (not rep-now?)))
                                 (hist2 (append hist esc-toks))
                                 (tc2   (fx+ tcomm (length esc-toks)))
                                 (nrep  (if rep-now? (fx+ rep-used 1) rep-used))
                                 (more? (fx< (fx+ ri 1) n-rounds))
                                 (do-blit? (and more? (not lazy-cp?) (fx>= work-slot 0))))
                            (if cold-r0?
                              (let-values (((rc clen _p0 _p1 comm-r ntok nft nfv nmg _rcm rdig rec)
                                            (%run-cold-bootstrap-round!
                                              sess work-slot unified-floor beam-w excl has-r?
                                              ri warm? nrep mrep rep-now? a-bps pdig)))
                                (if (not (fx= rc 0))
                                  (rollback! rc)
                                  (let ((nslot (if do-blit?
                                                 (mtl-graph-session-snapshot-slot! sess work-slot (fx+ (fx* ri 2) 11))
                                                 work-slot))
                                        (nhist (append hist2 comm-r)) (ntc (fx+ tc2 clen)))
                                    (if (and do-blit? (fx< nslot 0))
                                      (rollback! -8)
                                      (lp (fx+ ri 1) nslot do-blit? (if do-blit? ntc (if rep-now? tc2 cert-tcomm))
                                          (if do-blit? nhist (if rep-now? hist2 cert-hist))
                                          nft nfv nmg (fx+ tot-seeds 1) fwd-seeds
                                          ntc nhist ntok nrep rdig (cons rdig digs) (cons rec tel))))))
                              (let-values (((rc nch mcr xb wgi wrtok ntok nft nfv nmg fp? ncmp? ems pms p0 p1)
                                            (mtl-graph-eval-and-promote-multi-root-forest!
                                              sess ft2 fv2 beam-w recent-hist: (tail-up-to hist2 8)
                                              gamma: gamma rep-penalty: rpen exclude-toks: excl)))
                                (if (not (fx= rc 0))
                                  (rollback! rc)
                                  (let-values (((cok? rcm rdig)
                                                (mtl-graph-certify-zero-seed-round
                                                  ri (length ft2) (mtl-graph-count-unique-ints ft2)
                                                  mcr has-r? xb warm? (fx> ri 0) 0 0 nrep mrep rep-now? a-bps 0
                                                  p0 1 p1 (gpu-program-wave-gdn-readonly? g) wgi pdig)))
                                    (if (not cok?)
                                      (rollback! -7)
                                      (let ((nslot (if do-blit?
                                                     (mtl-graph-session-snapshot-slot! sess work-slot (fx+ (fx* ri 2) 11))
                                                     work-slot))
                                            (nhist (append hist2 (list wrtok))) (ntc (fx+ tc2 1))
                                            (rec (hash ("round" ri) ("mode" "zero_seed_multi_root")
                                                       ("root_count" (length ft2)) ("seed_waves" 0)
                                                       ("lazy_checkpoint" lazy-cp?) ("round_blit" do-blit?)
                                                       ("frontier_margin" mg2) ("basin_detected" dead?) ("basin_reason" b-rsn)
                                                       ("repulsed" rep-now?) ("repulsion_ms" rep-ms) ("added_prompt_tokens" 0)
                                                       ("chunk_count" nch) ("max_chunk_roots" mcr) ("selected_index" wgi)
                                                       ("fast_path" fp?) ("needs_compact" ncmp?)
                                                       ("promoted_tokens" (list wrtok)) ("committed_len" 1)
                                                       ("next_token" ntok) ("pre_pos" p0) ("post_pos" p1) ("seed_ms" 0.0)
                                                       ("eval_ms" ems) ("promote_ms" pms) ("cert_mask" rcm) ("digest" rdig))))
                                        (if (and do-blit? (fx< nslot 0))
                                          (rollback! -8)
                                          (lp (fx+ ri 1) nslot do-blit? (if do-blit? ntc (if rep-now? tc2 cert-tcomm))
                                              (if do-blit? nhist (if rep-now? hist2 cert-hist))
                                              nft nfv nmg tot-seeds fwd-seeds ntc nhist
                                              ntok nrep rdig (cons rdig digs) (cons rec tel)))))))))))))))))))))))
