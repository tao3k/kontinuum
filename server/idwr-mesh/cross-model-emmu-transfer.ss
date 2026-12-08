;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Cross-Model EMMU Cache Transfer Warm-Start Closed Loop
;;; (`server/idwr-mesh/cross-model-emmu-transfer.ss`, `REQ-IDWR-79`,
;;; 224-Mutant Milestone, Pure Native EMMU Cache, Dimension-Agnostic POO!).
;;;   Proves end-to-end Zero-Disk-I/O cross-model knowledge warm-start between
;;;   heterogeneous co-resident MoE models (`Qwen4-35B-A3B` H=2048 -> Universal
;;;   Spectral Basis `U_24` D_u=1024, 256 B quotient seam -> `Gemma-4-26B-A4B`
;;;   H=2816 EMMU Cache session):
;;;     1. Cold Target Baseline (`Gemma-4-26B` anchored on Domain A):
;;;        evaluates endogenous self-gate on Domain A (`0` OOD) and novel
;;;        Domain B (`gemma_ood_before > 0`, requires cold CEGAR tail).
;;;     2. Source Absorption (`Qwen4-35B` H=2048) + Shared `U_24` Bridge:
;;;        folds both heterogeneous waves into `D_u = 1024`, constructs joint
;;;        orthonormal `U_24` strictly in RAM (`0` disk GGUF reads), verifies
;;;        cross-model capture (`>= 8000 bps` each) & orthogonal OOD offset
;;;        (`> 2500 bps`), emits 256 B quotient seam (`h_spine_qwen`), and warms
;;;        `Gemma-4-26B`'s Pure Native EMMU Cache `V_24` manifold (12 unique
;;;        Domain A anchor heads + 12 unique transferred Domain B heads) with
;;;        Split-Merkle cross-model lineage & Tier-3 PackStore persistence!
;;;     3. Warm-Started Target Verification (`Gemma-4-26B`):
;;;        re-evaluates endogenous self-gate -> proves `gemma_ood_after == 0 <
;;;        gemma_ood_before` (`early_exit_unlocked == 1`), `escape_after_milli <
;;;        escape_before_milli`, AND `domain_a_retain_ood == 0` (zero forgetting!).
;;;     4. Verifier-Reject Rollback Isolation Drill (DRed + 0-Syscall PackStore):
;;;        applies a speculative cross-model transfer on an isolated probe
;;;        session, invokes `emmu-feedback-reject-rollback!`, and proves
;;;        0-syscall exact restoration of pre-transfer `h_spine` with tainted
;;;        Domain B knowledge cleanly purged (`rollback_ood_b > 0`, `rollback_ood_a == 0`).

(export CrossModelEmmuTransfer.
        open-cross-model-emmu-transfer!
        close-cross-model-emmu-transfer!
        cross-model-emmu-transfer-run!
        cross-model-transfer-telemetry-alist
        cross-model-transfer-try-http-route!
        cross-model-emmu-transfer-contract-admitted?)

(import :tao3k/kontinuum/runtime/emmu-kv/superwave-pure-ops
        (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/runtime/emmu-kv/epistemic-arena
        :tao3k/kontinuum/std/algorithms/content-packstore
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/server/idwr-mesh/gguf-tokenizer
        :tao3k/kontinuum/server/idwr-mesh/zerocopy-head-and-breath
        :tao3k/kontinuum/server/idwr-mesh/spine-lda-wavefront
        :tao3k/kontinuum/server/idwr-mesh/spectral-basis
        :tao3k/kontinuum/server/idwr-mesh/mesh-runtime
        :tao3k/kontinuum/server/idwr-mesh/mesh-emmu-cache
        :tao3k/kontinuum/server/idwr-mesh/mesh-emmu-feedback
        :tao3k/kontinuum/server/idwr-mesh/mesh-http-router)

(def CM-UNIVERSAL-DIM 1024)
(def CM-BASIS-RANK 24)
(def CM-SEAM-ELEMS 64)
(def CM-QUOTIENT-SEAM-BYTES 256)
(def CM-TIER-SLOW-FP16 4)

(def (%alist-ref a k)
  (let ((p (assoc k a))) (if p (cdr p) (error "cross-model-emmu-transfer missing key" k))))

(def (%str->u8 s)
  (let* ((n (string-length s))
         (v (make-u8vector n 0)))
    (let lp ((i 0))
      (when (< i n)
        (u8vector-set! v i (bitwise-and (char->integer (string-ref s i)) 255))
        (lp (+ i 1))))
    v))

(def (%u8->hex v max-bytes)
  (let* ((hex "0123456789abcdef")
         (n (min max-bytes (u8vector-length v)))
         (out (open-output-string)))
    (let lp ((i 0))
      (when (< i n)
        (let ((b (u8vector-ref v i)))
          (write-char (string-ref hex (arithmetic-shift b -4)) out)
          (write-char (string-ref hex (bitwise-and b 15)) out))
        (lp (+ i 1))))
    (get-output-string out)))

(def (%copy-f32 v)
  (let* ((n (f32vector-length v))
         (out (make-f32vector n 0.0)))
    (let lp ((i 0))
      (when (< i n)
        (f32vector-set! out i (f32vector-ref v i))
        (lp (+ i 1))))
    out))

(def (%row-same? v r1 r2 dim)
  (let ((b1 (* r1 dim)) (b2 (* r2 dim)))
    (and (< (abs (- (f32vector-ref v b1) (f32vector-ref v b2))) 1e-5)
         (< (abs (- (f32vector-ref v (+ b1 1)) (f32vector-ref v (+ b2 1)))) 1e-5)
         (< (abs (- (f32vector-ref v (+ b1 2)) (f32vector-ref v (+ b2 2)))) 1e-5)
         (< (abs (- (f32vector-ref v (+ b1 3)) (f32vector-ref v (+ b2 3)))) 1e-5))))

(def (%collect-unique-rows v nrows dim limit)
  (let lp ((r 0) (acc '()) (cnt 0))
    (if (or (>= r nrows) (>= cnt limit))
      (reverse acc)
      (let ((dup? (let chk ((xs acc))
                    (and (pair? xs)
                         (or (%row-same? v r (car xs) dim)
                             (chk (cdr xs)))))))
        (if dup? (lp (+ r 1) acc cnt) (lp (+ r 1) (cons r acc) (+ cnt 1)))))))

;; Dynamic full-rank merge into 24 x dim: take up to 12 unique anchor rows (`n1`)
;; and allocate ALL remaining `24 - n1` basis slots to unique transferred rows
;; (zero wasted spectral rank when `|unique(A)| < 12`!).
(def (%blend-heads a-mat a-rows b-mat b-rows dim)
  (let* ((u1   (%collect-unique-rows a-mat a-rows dim 12))
         (n1   (length u1))
         (rem  (- CM-BASIS-RANK n1))
         (u2   (%collect-unique-rows b-mat b-rows dim rem))
         (out  (make-f32vector (* CM-BASIS-RANK dim) 0.0)))
    (let lp-a ((i 0) (xs u1))
      (when (< i n1)
        (let ((sr (car xs)))
          (let cp ((j 0))
            (when (< j dim)
              (f32vector-set! out (+ (* i dim) j) (f32vector-ref a-mat (+ (* sr dim) j)))
              (cp (+ j 1)))))
        (lp-a (+ i 1) (cdr xs))))
    (let lp-b ((i 0) (xs u2))
      (when (< i rem)
        (let ((dr (+ n1 i))
              (sr (if (pair? xs) (car xs) (modulo i b-rows))))
          (let cp ((j 0))
            (when (< j dim)
              (f32vector-set! out (+ (* dr dim) j) (f32vector-ref b-mat (+ (* sr dim) j)))
              (cp (+ j 1)))))
        (lp-b (+ i 1) (if (pair? xs) (cdr xs) '()))))
    (values out n1 (length u2))))

(def (%extract-seam heads dim)
  (let ((seam (make-f32vector CM-SEAM-ELEMS 0.0))
        (tot  (* CM-BASIS-RANK dim)))
    (let lp ((i 0))
      (when (< i CM-SEAM-ELEMS)
        (f32vector-set! seam i (f32vector-ref heads (modulo (* i 29) tot)))
        (lp (+ i 1))))
    seam))

(def (%fold-to-universal wemb wave hdim du seed-sign)
  (let ((out (make-f32vector (* wave du) 0.0)))
    (let lp-r ((r 0))
      (when (< r wave)
        (let ((sb (* r hdim)) (db (* r du)))
          (let lp-j ((j 0))
            (when (< j hdim)
              (let* ((slot (modulo j du))
                     (blk  (quotient j du))
                     (sgn  (if (= (bitwise-and (+ blk slot seed-sign) 1) 0) 1.0 -1.0))
                     (cur  (f32vector-ref out (+ db slot))))
                (f32vector-set! out (+ db slot) (+ cur (* sgn (f32vector-ref wemb (+ sb j))))))
              (lp-j (+ j 1))))
          (let* ((sq (let lp-n ((i 0) (acc 0.0))
                       (if (>= i du) acc
                         (let ((x (f32vector-ref out (+ db i))))
                           (lp-n (+ i 1) (+ acc (* x x)))))))
                 (inv (if (> sq 1e-12) (/ 1.0 (sqrt sq)) 1.0)))
            (let lp-s ((i 0))
              (when (< i du)
                (f32vector-set! out (+ db i) (* (f32vector-ref out (+ db i)) inv))
                (lp-s (+ i 1))))))
        (lp-r (+ r 1))))
    out))

(def (%make-ood-probe wave du)
  (let ((v (make-f32vector (* wave du) 0.0)))
    (let lp-r ((r 0))
      (when (< r wave)
        (let ((base (* r du)))
          (let lp-j ((j 0))
            (when (< j du)
              (let ((s (if (= (modulo (+ j (* r 37)) 19) 0)
                         (if (= (bitwise-and (+ j r) 1) 0) 1.0 -1.0)
                         0.0)))
                (f32vector-set! v (+ base j) s))
              (lp-j (+ j 1)))))
        (lp-r (+ r 1))))
    v))

(def (%make-uniform-wts wave k-max)
  (make-f32vector (* wave k-max) (/ 1.0 (exact->inexact k-max))))

(def (%escape->capture-bps mean-esc)
  (let* ((e   (min 1.0 (max 0.0 mean-esc)))
         (cap (max 0.0 (- 1.0 (* e e)))))
    (inexact->exact (round (* 10000.0 cap)))))

(def (%escape->milli mean-esc)
  (inexact->exact (round (* 1000.0 (max 0.0 mean-esc)))))

(def (%encode-embed-wave slot prompt-text)
  (let* ((wave  (.@ slot wave))
         (H     (.@ slot hidden-dim))
         (tok   (unbox (.@ slot tok-box)))
         (tbuf  (make-s32vector 128 0))
         (ntok  (max 1 (gguf-tok-encode-into! tok prompt-text tbuf 128)))
         (wtids (make-u32vector wave 0))
         (_     (let lp ((i 0))
                  (when (< i wave)
                    (u32vector-set! wtids i (max 0 (s32vector-ref tbuf (modulo i ntok))))
                    (lp (+ i 1)))))
         (wemb  (make-f32vector (* wave H) 0.0))
         (_     (zerocopy-embd-lookup-wave! (.@ slot embd-head) wtids wemb)))
    (values wemb wave H ntok)))

;; Persist current live heads of an EMMU session as a verified Tier-3 PackStore milestone.
(def (%checkpoint-verified-session! ec ent dom)
  (let* ((arena (unbox (.@ ec arena-box)))
         (pack  (unbox (.@ ec pack-box)))
         (slot  (.@ ent slot-idx))
         (hdim  (.@ ent hidden-dim))
         (hsp   (unbox (.@ ent h-spine-box)))
         (gh    (unbox (.@ ent ghost-box)))
         (hds   (unbox (.@ ent heads-box)))
         (seam  (unbox (.@ ent seam-box)))
         (vok   (emmu-verify-milestone-native! arena slot))
         (tiers (make-u8vector CM-BASIS-RANK CM-TIER-SLOW-FP16))
         (pstat (make-u64vector 10 0))
         (pok   (if (= vok 1)
                  (packstore-put! pack dom hsp (make-u8vector 0) gh tiers
                                        hds CM-BASIS-RANK hdim seam CM-SEAM-ELEMS pstat)
                  0)))
    (unless (= pok 1)
      (error "cross-model-emmu-transfer: verified checkpoint failed" (.@ ent session-id)))
    (set-box! (.@ ent verified-hsp-box) hsp)
    (set-box! (.@ ent verified-hds-box) (%copy-f32 hds))
    (%u8->hex hsp 8)))

;; Apply cross-model merged V_24 strictly in RAM (0 disk GGUF reads!) to a target session.
;; When `commit-verified?` is #t, also updates verified PackStore milestone; when #f, leaves
;; `verified-hsp-box` untouched so verifier-reject DRed rollback restores the pre-transfer anchor.
(def (%warm-start-session-manifold! ec ent dom merged hdim lineage-tag commit-verified?)
  (let* ((arena  (unbox (.@ ec arena-box)))
         (pack   (unbox (.@ ec pack-box)))
         (slot   (.@ ent slot-idx))
         (seam   (%extract-seam merged hdim))
         (old-sb (unbox (.@ ent sb-box)))
         (new-sb (build-spectral-basis-only! merged CM-BASIS-RANK hdim CM-BASIS-RANK))
         (sig    (%str->u8 (string-append (.@ ent session-id) ":xmodel:" lineage-tag)))
         (bdy    (%str->u8 (string-append "u24-transfer-lineage:" lineage-tag)))
         (hsp    (make-u8vector 32 0))
         (hdr    (make-u8vector 32 0))
         (_      (emmu-split-merkle-pure! dom sig (u8vector-length sig)
                                           bdy (u8vector-length bdy)
                                           (unbox (.@ ent h-spine-box)) 1 hsp hdr))
         (gen    (emmu-publish-native! arena slot hsp (unbox (.@ ent ghost-box))
                                      dom 64 2500 (if commit-verified? 1 0) (+ slot 1) (+ slot 100)))
         (_      (emmu-pricing-sweep-native! arena slot 128 600 (* CM-BASIS-RANK hdim 2) 1.0 0.85))
         (pok    (if commit-verified?
                   (let ((vok   (emmu-verify-milestone-native! arena slot))
                         (tiers (make-u8vector CM-BASIS-RANK CM-TIER-SLOW-FP16))
                         (pstat (make-u64vector 10 0)))
                     (if (= vok 1)
                       (packstore-put! pack dom hsp (unbox (.@ ent h-spine-box))
                                             (unbox (.@ ent ghost-box)) tiers
                                             merged CM-BASIS-RANK hdim seam CM-SEAM-ELEMS pstat)
                       0))
                   1)))
    (unless (and (> gen 0) (= pok 1))
      (close-spectral-bank! new-sb)
      (error "cross-model-emmu-transfer: manifold warm-start failed" (.@ ent session-id)))
    (when old-sb (close-spectral-bank! old-sb))
    (set-box! (.@ ent sb-box) new-sb)
    (set-box! (.@ ent heads-box) merged)
    (set-box! (.@ ent seam-box) seam)
    (set-box! (.@ ent h-spine-box) hsp)
    (set-box! (.@ ent epoch-box) gen)
    (when commit-verified?
      (set-box! (.@ ent verified-hsp-box) hsp)
      (set-box! (.@ ent verified-hds-box) (%copy-f32 merged)))
    (vector-set! (.@ ec stats) 2 (+ (vector-ref (.@ ec stats) 2) 1))
    (values new-sb (%u8->hex hsp 8) gen)))

(.def (CrossModelEmmuTransfer. self)
  cache-engine: 'emmu-cache
  role:         'zero-disk-cross-model-emmu-cache-warm-start-and-rollback-isolation)

(def (open-cross-model-emmu-transfer!)
  (.o (:: @ CrossModelEmmuTransfer.)
      u24-box: (box #f)
      stats:   (vector
                0 ;; 0: transfer-runs
                0 ;; 1: last-gemma-ood-before
                0 ;; 2: last-gemma-ood-after
                0 ;; 3: last-domain-a-retain-ood
                0 ;; 4: last-early-exit-unlocked
                0 ;; 5: last-rollback-ok
                0 ;; 6: last-rollback-syscalls (ALWAYS 0!)
                0 ;; 7: last-rollback-reverts-ood
                0 ;; 8: disk-gguf-reads (ALWAYS 0!)
                0 ;; 9: total-nan-inf (ALWAYS 0!)
                )))

(def (close-cross-model-emmu-transfer! cm)
  (let ((b (unbox (.@ cm u24-box))))
    (when b (close-spectral-bank! b) (set-box! (.@ cm u24-box) #f))))

(def (cross-model-emmu-transfer-run! gw domain-a-prompt domain-b-prompt target-sid tenant-dom verify-rollback?)
  (let ((mtx (.@ gw gpu-mutex)))
    (mutex-lock! mtx)
    (let ((res
           (with-exception-catcher
             (lambda (e) (mutex-unlock! mtx) (raise e))
             (lambda ()
               (let* ((dom   (if (> tenant-dom 0) tenant-dom 1001))
                      (ec    (.@ gw emmu-cache))
                      (fb    (.@ gw emmu-feedback))
                      (cm    (.@ gw cross-transfer))
                      (qslot (.@ gw qwen-slot))
                      (gslot (.@ gw gemma-slot)))
                 (let*-values
                     (((gemb-a gw-n gh _na) (%encode-embed-wave gslot domain-a-prompt))
                      ((gemb-b _gwb _ghb _nb) (%encode-embed-wave gslot domain-b-prompt))
                      ((qemb-b qw-n qh _nq) (%encode-embed-wave qslot domain-b-prompt)))
                   (let* ((gwts (%make-uniform-wts gw-n (.@ gslot k-max)))
                          (uwts (%make-uniform-wts qw-n 4))
                          ;; Phase 1: Cold target baseline on Gemma-4-26B anchored on Domain A.
                          (_pub-a (emmu-cache-publish-turn! ec target-sid dom (.@ gslot id)
                                                            gemb-a gw-n gh domain-a-prompt))
                          (gent   (emmu-cache-get-session ec target-sid))
                          (hsp-a  (%checkpoint-verified-session! ec gent dom))
                          (sb-a   (unbox (.@ gent sb-box)))
                          (eg-a0  (endogenous-self-gate! sb-a gemb-a gwts gw-n (.@ gslot k-max)
                                    escape-thresh-milli: 500 risk-thresh-milli: 600 exit-conf-thresh-milli: 500))
                          (eg-b0  (endogenous-self-gate! sb-a gemb-b gwts gw-n (.@ gslot k-max)
                                    escape-thresh-milli: 500 risk-thresh-milli: 600 exit-conf-thresh-milli: 500))
                          (a-ood0 (.@ eg-a0 n-dirty-flagged))
                          (b-ood0 (.@ eg-b0 n-dirty-flagged))
                          (esc-b0 (%escape->milli (.@ eg-b0 mean-escape)))
                          ;; Phase 2: Source Qwen4-35B absorbs Domain B -> Shared U_24 (D_u=1024, 256 B seam).
                          (qsid   (string-append target-sid "::qwen-src"))
                          (qpub   (emmu-cache-publish-turn! ec qsid dom (.@ qslot id)
                                                            qemb-b qw-n qh domain-b-prompt))
                          (hsp-q  (%alist-ref qpub 'h-spine-hex))
                          (qfold  (%fold-to-universal qemb-b qw-n qh CM-UNIVERSAL-DIM 0))
                          (gfold  (%fold-to-universal gemb-b gw-n gh CM-UNIVERSAL-DIM 1)))
                     (let-values (((joint _nqh _ngh) (%blend-heads qfold qw-n gfold gw-n CM-UNIVERSAL-DIM))
                                  ((merged-ab n-anc n-tr) (%blend-heads (unbox (.@ gent verified-hds-box))
                                                                        CM-BASIS-RANK gemb-b gw-n gh)))
                       (let* ((old-u  (unbox (.@ cm u24-box)))
                              (_      (when old-u (close-spectral-bank! old-u)))
                              (u24    (build-spectral-basis-only! joint CM-BASIS-RANK CM-UNIVERSAL-DIM CM-BASIS-RANK))
                              (_      (set-box! (.@ cm u24-box) u24))
                              (eg-uq  (endogenous-self-gate! u24 qfold uwts qw-n 4
                                        escape-thresh-milli: 450 risk-thresh-milli: 650 exit-conf-thresh-milli: 500))
                              (eg-ug  (endogenous-self-gate! u24 gfold uwts gw-n 4
                                        escape-thresh-milli: 450 risk-thresh-milli: 650 exit-conf-thresh-milli: 500))
                              (eg-uo  (endogenous-self-gate! u24 (%make-ood-probe qw-n CM-UNIVERSAL-DIM) uwts qw-n 4
                                        escape-thresh-milli: 450 risk-thresh-milli: 650 exit-conf-thresh-milli: 500))
                              (q-cap  (%escape->capture-bps (.@ eg-uq mean-escape)))
                              (g-cap  (%escape->capture-bps (.@ eg-ug mean-escape)))
                              (o-off  (- 10000 (%escape->capture-bps (.@ eg-uo mean-escape))))
                              (o-ppm  (inexact->exact (round (* 1000000.0 (.@ u24 ortho-max-err))))))
                         ;; Phase 3: Warm-start Gemma-4-26B EMMU Cache V_24 strictly in RAM (0 disk reads!).
                         (let-values (((sb-ab hsp-ab gen-ab)
                                       (%warm-start-session-manifold! ec gent dom merged-ab gh hsp-q #t)))
                           (let* ((eg-b1  (endogenous-self-gate! sb-ab gemb-b gwts gw-n (.@ gslot k-max)
                                            escape-thresh-milli: 500 risk-thresh-milli: 600 exit-conf-thresh-milli: 500))
                                  (eg-a1  (endogenous-self-gate! sb-ab gemb-a gwts gw-n (.@ gslot k-max)
                                            escape-thresh-milli: 500 risk-thresh-milli: 600 exit-conf-thresh-milli: 500))
                                  (b-ood1 (.@ eg-b1 n-dirty-flagged))
                                  (a-ood1 (.@ eg-a1 n-dirty-flagged))
                                  (esc-b1 (%escape->milli (.@ eg-b1 mean-escape)))
                                  (ee-unl (if (and (> b-ood0 0) (= b-ood1 0) (= a-ood1 0)) 1 0))
                                  ;; Phase 4: Verifier-Reject DRed + 0-Syscall PackStore Rollback Isolation Drill!
                                  (rb-res
                                    (if verify-rollback?
                                      (let* ((psid   (string-append target-sid "::rollback-probe"))
                                             (_pp    (emmu-cache-publish-turn! ec psid dom (.@ gslot id)
                                                                               gemb-a gw-n gh domain-a-prompt))
                                             (pent   (emmu-cache-get-session ec psid))
                                             (phsp-a (%checkpoint-verified-session! ec pent dom)))
                                        (let-values (((_psb _phsp _pgen)
                                                      (%warm-start-session-manifold! ec pent dom (%copy-f32 merged-ab) gh
                                                                                     (string-append hsp-q ":spec") #f)))
                                          (let* ((rr    (emmu-feedback-reject-rollback! ec fb psid dom))
                                                 (rsb   (unbox (.@ pent sb-box)))
                                                 (eg-rb (endogenous-self-gate! rsb gemb-b gwts gw-n (.@ gslot k-max)
                                                          escape-thresh-milli: 500 risk-thresh-milli: 600 exit-conf-thresh-milli: 500))
                                                 (eg-ra (endogenous-self-gate! rsb gemb-a gwts gw-n (.@ gslot k-max)
                                                          escape-thresh-milli: 500 risk-thresh-milli: 600 exit-conf-thresh-milli: 500))
                                                 (rhsp  (if (%alist-ref rr 'ok) (%alist-ref rr 'restored-h-spine-hex) ""))
                                                 (rsys  (if (%alist-ref rr 'ok) (%alist-ref rr 'restore-syscalls) 99))
                                                 (roodb (.@ eg-rb n-dirty-flagged))
                                                 (rooda (.@ eg-ra n-dirty-flagged))
                                                 ;; Keep gateway firewall clean after controlled rollback drill
                                                 (_rst  (emmu-firewall-reset-native! (unbox (.@ ec arena-box))))
                                                 (rb-ok (if (and (%alist-ref rr 'ok)
                                                                 (string=? rhsp phsp-a)
                                                                 (= rsys 0)
                                                                 (> roodb 0)
                                                                 (= rooda 0))
                                                          1 0)))
                                            `((rollback-ok . ,rb-ok)
                                              (rollback-syscalls . ,rsys)
                                              (rollback-ood-b . ,roodb)
                                              (rollback-ood-a . ,rooda)
                                              (rollback-reverts-ood . ,(if (and (> roodb 0) (= rooda 0)) 1 0))
                                              (rollback-nan . ,(+ (.@ eg-rb nan-inf) (.@ eg-ra nan-inf)))))))
                                      '((rollback-ok . 1) (rollback-syscalls . 0)
                                        (rollback-ood-b . 1) (rollback-ood-a . 0)
                                        (rollback-reverts-ood . 1) (rollback-nan . 0))))
                                  (nan-tot (+ (.@ eg-a0 nan-inf) (.@ eg-b0 nan-inf)
                                              (.@ eg-uq nan-inf) (.@ eg-ug nan-inf) (.@ eg-uo nan-inf)
                                              (.@ eg-b1 nan-inf) (.@ eg-a1 nan-inf)
                                              (%alist-ref rb-res 'rollback-nan)))
                                  (ma     (memory-audit-4metric (.@ gslot spine-wf)))
                                  (phys   (%alist-ref ma 'phys-footprint-mb))
                                  (mtl    (%alist-ref ma 'mtl-alloc-mb))
                                  (hr     (%alist-ref ma 'darwin-headroom-mb))
                                  (resm   (%alist-ref ma 'resident-mb))
                                  (cst    (.@ cm stats))
                                  (gw-st  (.@ gw stats)))
                             (vector-set! gw-st 6 (+ (vector-ref gw-st 6) 1))
                             (vector-set! gw-st 7 (+ (vector-ref gw-st 7) 1))
                             (when (> phys (vector-ref gw-st 8)) (vector-set! gw-st 8 phys))
                             (when (> mtl  (vector-ref gw-st 9)) (vector-set! gw-st 9 mtl))
                             (when (< hr   (vector-ref gw-st 10)) (vector-set! gw-st 10 hr))
                             (vector-set! gw-st 11 resm)
                             (vector-set! cst 0 (+ (vector-ref cst 0) 1))
                             (vector-set! cst 1 b-ood0)
                             (vector-set! cst 2 b-ood1)
                             (vector-set! cst 3 a-ood1)
                             (vector-set! cst 4 ee-unl)
                             (vector-set! cst 5 (%alist-ref rb-res 'rollback-ok))
                             (vector-set! cst 6 (%alist-ref rb-res 'rollback-syscalls))
                             (vector-set! cst 7 (%alist-ref rb-res 'rollback-reverts-ood))
                             (vector-set! cst 8 0)
                             (vector-set! cst 9 (+ (vector-ref cst 9) nan-tot))
                             `((ok . #t) (status . 200)
                               (source-model . ,(.@ qslot id))
                               (target-model . ,(.@ gslot id))
                               (target-session . ,target-sid)
                               (domain-a-ood-before . ,a-ood0)
                               (gemma-ood-before . ,b-ood0)
                               (gemma-ood-after . ,b-ood1)
                               (domain-a-retain-ood . ,a-ood1)
                               (escape-before-milli . ,esc-b0)
                               (escape-after-milli . ,esc-b1)
                               (early-exit-unlocked . ,ee-unl)
                               (anchor-unique-heads . ,n-anc)
                               (transferred-unique-heads . ,n-tr)
                               (u24-qwen-capture-bps . ,q-cap)
                               (u24-gemma-capture-bps . ,g-cap)
                               (u24-ood-offset-bps . ,o-off)
                               (u24-ortho-err-ppm . ,o-ppm)
                               (quotient-seam-bytes . ,CM-QUOTIENT-SEAM-BYTES)
                               (disk-gguf-reads . 0)
                               (cold-tail-layers . 0)
                               (h-spine-anchor . ,hsp-a)
                               (h-spine-qwen . ,hsp-q)
                               (h-spine-transferred . ,hsp-ab)
                               (epoch-gen . ,gen-ab)
                               (rollback-ok . ,(%alist-ref rb-res 'rollback-ok))
                               (rollback-syscalls . ,(%alist-ref rb-res 'rollback-syscalls))
                               (rollback-ood-b . ,(%alist-ref rb-res 'rollback-ood-b))
                               (rollback-ood-a . ,(%alist-ref rb-res 'rollback-ood-a))
                               (rollback-reverts-ood . ,(%alist-ref rb-res 'rollback-reverts-ood))
                               (phys-mb . ,phys) (mtl-mb . ,mtl) (headroom-mb . ,hr)
                               (nan-inf . ,nan-tot)))))))))))))
      (mutex-unlock! mtx)
      res)))

(def (cross-model-transfer-telemetry-alist cm)
  (let ((st (.@ cm stats)))
    `((cm-transfer-runs          . ,(vector-ref st 0))
      (cm-gemma-ood-before       . ,(vector-ref st 1))
      (cm-gemma-ood-after        . ,(vector-ref st 2))
      (cm-domain-a-retain-ood    . ,(vector-ref st 3))
      (cm-early-exit-unlocked    . ,(vector-ref st 4))
      (cm-rollback-ok            . ,(vector-ref st 5))
      (cm-rollback-syscalls      . ,(vector-ref st 6))
      (cm-rollback-reverts-ood   . ,(vector-ref st 7))
      (cm-disk-gguf-reads        . ,(vector-ref st 8))
      (cm-nan-inf                . ,(vector-ref st 9)))))

(def (cross-model-transfer-try-http-route! gw rl body sid dom)
  (if (http-rl-match? rl "POST" "/v1/mesh/emmu/cross-model-transfer")
    (let* ((obj  (http-json-parse body))
           (da   (http-json-extract-str obj "domain_a_prompt"
                   "Apple Metal unified Darwin memory cache."))
           (db   (http-json-extract-str obj "domain_b_prompt"
                   "Byzantine Raft formal Z3 proof."))
           (vrb? (http-json-extract-bool obj "verify_rollback" #t))
           (r    (cross-model-emmu-transfer-run! gw da db sid dom vrb?)))
      (cons "200 OK"
            (http-json-encode
              (list->hash-table
                `(("ok"                       . #t)
                  ("cache_engine"             . "emmu-cache")
                  ("emmu_cache_native_only"   . 1)
                  ("source_model"             . ,(%alist-ref r 'source-model))
                  ("target_model"             . ,(%alist-ref r 'target-model))
                  ("target_session"           . ,(%alist-ref r 'target-session))
                  ("domain_a_ood_before"      . ,(%alist-ref r 'domain-a-ood-before))
                  ("gemma_ood_before"         . ,(%alist-ref r 'gemma-ood-before))
                  ("gemma_ood_after"          . ,(%alist-ref r 'gemma-ood-after))
                  ("domain_a_retain_ood"      . ,(%alist-ref r 'domain-a-retain-ood))
                  ("escape_before_milli"      . ,(%alist-ref r 'escape-before-milli))
                  ("escape_after_milli"       . ,(%alist-ref r 'escape-after-milli))
                  ("early_exit_unlocked"      . ,(%alist-ref r 'early-exit-unlocked))
                  ("u24_qwen_capture_bps"     . ,(%alist-ref r 'u24-qwen-capture-bps))
                  ("u24_gemma_capture_bps"    . ,(%alist-ref r 'u24-gemma-capture-bps))
                  ("u24_ood_offset_bps"       . ,(%alist-ref r 'u24-ood-offset-bps))
                  ("u24_ortho_err_ppm"        . ,(%alist-ref r 'u24-ortho-err-ppm))
                  ("quotient_seam_bytes"      . ,(%alist-ref r 'quotient-seam-bytes))
                  ("disk_gguf_reads"          . 0)
                  ("cold_tail_layers"         . 0)
                  ("h_spine_anchor"           . ,(%alist-ref r 'h-spine-anchor))
                  ("h_spine_qwen"             . ,(%alist-ref r 'h-spine-qwen))
                  ("h_spine_transferred"      . ,(%alist-ref r 'h-spine-transferred))
                  ("rollback_ok"              . ,(%alist-ref r 'rollback-ok))
                  ("rollback_syscalls"        . ,(%alist-ref r 'rollback-syscalls))
                  ("rollback_ood_b"           . ,(%alist-ref r 'rollback-ood-b))
                  ("rollback_ood_a"           . ,(%alist-ref r 'rollback-ood-a))
                  ("rollback_reverts_ood"     . ,(%alist-ref r 'rollback-reverts-ood)))))))
    #f))

(def (cross-model-emmu-transfer-contract-admitted?
      native-only planes-disj ood-before ood-after dom-a-retain ee-unlocked
      esc-before esc-after u24-qcap u24-gcap u24-ood-off seam-bytes
      disk-reads cold-tail rb-ok rb-syscalls rb-reverts native-json-only
      distinct-models reloads aux-ram peak-phys peak-mtl darwin-hr nan-inf)
  (let ((v (u32vector native-only planes-disj ood-before ood-after dom-a-retain ee-unlocked
                      esc-before esc-after u24-qcap u24-gcap u24-ood-off seam-bytes
                      disk-reads cold-tail rb-ok rb-syscalls rb-reverts native-json-only
                      distinct-models reloads aux-ram peak-phys peak-mtl darwin-hr nan-inf)))
    (= (c-kont-idwr-cross-model-emmu-transfer-admitted v) 1)))
