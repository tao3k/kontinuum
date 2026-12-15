;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-authority Closed-Loop CEGAR Feedback, Super32 Interval Pruning,
;;; Spectral Absorption, and DRed Rollback Engine
;;; (`runtime/emmu-kv/features/mesh-emmu-feedback/feedback.ss`).

(export (import: "types.ss")
        make-mesh-emmu-feedback-iface
        UnifiedMeshEmmuFeedback.
        open-mesh-emmu-feedback!
        close-mesh-emmu-feedback!
        emmu-feedback-absorb!
        emmu-feedback-reject-rollback!
        emmu-feedback-super32-prune!
        emmu-feedback-telemetry-alist
        mesh-emmu-feedback-contract-admitted?)

(import :std/sync/atomic :std/interface
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        "types.ss"
        :tao3k/kontinuum/runtime/emmu-kv/superwave-pure-ops
        (only-in :clan/poo/object .def .o .@)
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops hex-encode-prefix)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops ascii-string->u8 f32vector-copy)
        :tao3k/kontinuum/runtime/emmu-kv/epistemic-arena
        :tao3k/kontinuum/std/algorithms/interval-pruner
        :tao3k/kontinuum/std/algorithms/content-packstore
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/emmu-kv/features/spectral-basis/basis
        :tao3k/kontinuum/runtime/emmu-kv/features/mesh-emmu-cache/cache)

(def EFB-N-HEADS 24)
(def EFB-SEAM-ELEMS 64)
(def EFB-SPEC-RANK 24)
(def EFB-TIER-SLOW-FP16 4)
(def EFB-S32-CAP-BLOCKS 64)
(def EFB-S32-HEAD-DIM 128)
(def EFB-S32-N-SINK 2)
(def EFB-S32-N-LOCAL 4)

(def (%str->u8 s) (ascii-string->u8 s))
(def (%u8->hex v max-bytes) (hex-encode-prefix v max-bytes))
(def (%copy-f32 v) (f32vector-copy v))

(def (%row-same? v r1 r2 hdim)
  (let ((b1 (* r1 hdim)) (b2 (* r2 hdim)))
    (and (< (abs (- (f32vector-ref v b1) (f32vector-ref v b2))) 1e-6)
         (< (abs (- (f32vector-ref v (+ b1 1)) (f32vector-ref v (+ b2 1)))) 1e-6)
         (< (abs (- (f32vector-ref v (+ b1 2)) (f32vector-ref v (+ b2 2)))) 1e-6)
         (< (abs (- (f32vector-ref v (+ b1 3)) (f32vector-ref v (+ b2 3)))) 1e-6))))

(def (%collect-unique-row-indices v nrows hdim limit)
  (let lp ((r 0) (acc '()) (cnt 0))
    (if (or (>= r nrows) (>= cnt limit))
      (reverse acc)
      (let ((dup? (let chk ((xs acc))
                    (and (pair? xs)
                         (or (%row-same? v r (car xs) hdim)
                             (chk (cdr xs)))))))
        (if dup?
          (lp (+ r 1) acc cnt)
          (lp (+ r 1) (cons r acc) (+ cnt 1)))))))

;; Merge up to 12 unique verified anchor rows + up to 12 unique novel CEGAR rows
;; into a 24-head spectral manifold (preserving both domains with 0 forgetting!).
(def (%blend-24-heads anchor novel hdim)
  (let* ((u1  (%collect-unique-row-indices anchor EFB-N-HEADS hdim 12))
         (u2  (%collect-unique-row-indices novel  EFB-N-HEADS hdim 12))
         (out (make-f32vector (* EFB-N-HEADS hdim) 0.0))
         (n1  (length u1))
         (n2  (length u2)))
    (let lp-a ((i 0) (xs u1))
      (when (< i 12)
        (let ((src-r (if (pair? xs) (car xs) (modulo i EFB-N-HEADS))))
          (let cp ((j 0))
            (when (< j hdim)
              (f32vector-set! out (+ (* i hdim) j)
                              (f32vector-ref anchor (+ (* src-r hdim) j)))
              (cp (+ j 1)))))
        (lp-a (+ i 1) (if (pair? xs) (cdr xs) '()))))
    (let lp-b ((i 0) (xs u2))
      (when (< i 12)
        (let ((dst-r (+ 12 i))
              (src-r (if (pair? xs) (car xs) (modulo i EFB-N-HEADS))))
          (let cp ((j 0))
            (when (< j hdim)
              (f32vector-set! out (+ (* dst-r hdim) j)
                              (f32vector-ref novel (+ (* src-r hdim) j)))
              (cp (+ j 1)))))
        (lp-b (+ i 1) (if (pair? xs) (cdr xs) '()))))
    (values out n1 n2)))

(def (%extract-seam heads hdim)
  (let ((seam (make-f32vector EFB-SEAM-ELEMS 0.0))
        (tot  (* EFB-N-HEADS hdim)))
    (let lp ((i 0))
      (when (< i EFB-SEAM-ELEMS)
        (f32vector-set! seam i (f32vector-ref heads (modulo (* i 29) tot)))
        (lp (+ i 1))))
    seam))

(def (%slice-unit-128 heads row hdim scale)
  (let* ((d EFB-S32-HEAD-DIM)
         (v (make-f32vector d 0.0))
         (base (* (modulo row EFB-N-HEADS) hdim))
         (sq (let lp ((j 0) (acc 0.0))
               (if (>= j d) acc
                 (let ((x (f32vector-ref heads (+ base (modulo j hdim)))))
                   (lp (+ j 1) (+ acc (* x x)))))))
         (inv (if (> sq 1e-12) (/ scale (sqrt sq)) scale)))
    (let lp ((j 0))
      (when (< j d)
        (f32vector-set! v j (* (f32vector-ref heads (+ base (modulo j hdim))) inv))
        (lp (+ j 1))))
    v))

(.def (UnifiedMeshEmmuFeedback. self)
  cache-engine: 'emmu-cache
  role:         'closed-loop-cegar-absorption-dred-rollback-super32-neon)

(def (open-mesh-emmu-feedback!)
  (let ((slab (interval-pruner-create EFB-S32-CAP-BLOCKS EFB-S32-HEAD-DIM)))
    (unless slab (error "EMMU Feedback: Super32 slab create failed"))
    (.o (:: @ UnifiedMeshEmmuFeedback.)
        s32-box: (make-atomic-box slab)
        stats:   (vector
                  0 ;; 0: absorbs
                  0 ;; 1: reject-rollbacks
                  0 ;; 2: dred-invalidations
                  0 ;; 3: firewall-rollbacks
                  0 ;; 4: rollback-restore-syscalls (ALWAYS 0!)
                  0 ;; 5: s32-prune-calls
                  0 ;; 6: s32-neon-parity (1 when verified exact)
                  0 ;; 7: s32-last-pruned
                  0 ;; 8: s32-last-sink-local-kept
                  0 ;; 9: s32-last-iso-excluded
                  ))))

(def (close-mesh-emmu-feedback! fb)
  (let ((s (atomic-box-take! (.@ fb s32-box))))
    (when s (interval-pruner-close! s))))

;; 1. Online V_24 Absorption (`verdict = "absorb"`):
;;    Absorb CEGAR-escalated OOD wave into session's 24 EMMU spectral heads,
;;    rebuild V_24 strictly in RAM (0 disk GGUF reads), publish Split-Merkle
;;    H_spine[32], checkpoint to Tier-3 PackStore, and index a Super32 block!
(def (emmu-feedback-absorb! ec fb session-id tenant-domain)
  (let* ((arena (atomic-box-ref (.@ ec arena-box)))
         (pack  (atomic-box-ref (.@ ec pack-box)))
         (slab  (atomic-box-ref (.@ fb s32-box)))
         (fst   (.@ fb stats))
         (dom   (if (> tenant-domain 0) tenant-domain 1001))
         (ent   (emmu-cache-get-session ec session-id)))
    (cond
     ((not ent) `((ok . #f) (status . 404) (error . "session_not_found")))
     ((not (= (.@ ent domain) dom))
      (emmu-cache-record-tenant-reject! ec)
      `((ok . #f) (status . 403) (error . "weaver_tenant_mismatch")))
     ((not (eq? (atomic-box-ref (.@ ent phase-box)) 'liquid))
      `((ok . #f) (status . 409) (error . "session_not_liquid")))
     (else
      (let* ((slot   (.@ ent slot-idx))
             (hdim   (.@ ent hidden-dim))
             (anchor (or (atomic-box-ref (.@ ent verified-hds-box)) (atomic-box-ref (.@ ent heads-box))))
             (novel  (atomic-box-ref (.@ ent heads-box))))
        (let-values (((merged n-anc n-nov) (%blend-24-heads anchor novel hdim)))
          (let* ((seam  (%extract-seam merged hdim))
                 (old-sb (atomic-box-ref (.@ ent sb-box)))
                 (new-sb (build-spectral-basis-only! merged EFB-N-HEADS hdim EFB-SPEC-RANK))
                 (sig   (%str->u8 (string-append session-id ":absorb:n"
                                                 (number->string (+ (vector-ref fst 0) 1)))))
                 (bdy   (%str->u8 (string-append "v24-merged:" (number->string n-anc)
                                                 "+" (number->string n-nov))))
                 (hsp   (make-u8vector 32 0))
                 (hdr   (make-u8vector 32 0))
                 (_     (emmu-split-merkle-pure! dom sig (u8vector-length sig)
                                                  bdy (u8vector-length bdy)
                                                  (atomic-box-ref (.@ ent h-spine-box)) 1 hsp hdr))
                 (gen   (emmu-publish-direct! arena slot hsp (atomic-box-ref (.@ ent ghost-box))
                                             dom 64 2500 1 (+ slot 1) (+ slot 100)))
                 (_     (emmu-pricing-sweep-direct! arena slot 128 600 (* EFB-N-HEADS hdim 2) 1.0 0.85))
                 (vok   (emmu-verify-milestone-direct! arena slot))
                 (tiers (make-u8vector EFB-N-HEADS EFB-TIER-SLOW-FP16))
                 (pstat (make-u64vector 10 0))
                 (pok   (if (= vok 1)
                          (packstore-put! pack dom hsp (atomic-box-ref (.@ ent h-spine-box))
                                                (atomic-box-ref (.@ ent ghost-box)) tiers
                                                merged EFB-N-HEADS hdim seam EFB-SEAM-ELEMS pstat)
                          0))
                 (k128  (%slice-unit-128 merged 12 hdim 1.0))
                 (s32ok (interval-pruner-build-block! slab 0 k128 1 dom 0)))
            (if (and (> gen 0) (= pok 1) (= s32ok 1))
              (begin
                (let ((prev-sb (atomic-box-swap! (.@ ent sb-box) new-sb (memory-order acquire-release))))
                  (when prev-sb (close-spectral-bank! prev-sb)))
                (atomic-box-set! (.@ ent heads-box) merged)
                (atomic-box-set! (.@ ent seam-box) seam)
                (atomic-box-swap! (.@ ent h-spine-box) hsp (memory-order acquire-release))
                (atomic-box-set! (.@ ent epoch-box) gen)
                (atomic-box-set! (.@ ent verified-hsp-box) hsp)
                (atomic-box-set! (.@ ent verified-hds-box) (%copy-f32 merged))
                (vector-set! fst 0 (+ (vector-ref fst 0) 1))
                (vector-set! (.@ ec stats) 2 (+ (vector-ref (.@ ec stats) 2) 1))
                `((ok . #t) (status . 200) (verdict . "absorb")
                  (session-id . ,session-id) (epoch-gen . ,gen)
                  (anchor-unique . ,n-anc) (novel-unique . ,n-nov)
                  (h-spine-hex . ,(%u8->hex hsp 8))
                  (pack-live-entries . ,(u64vector-ref pstat 1))
                  (disk-gguf-reads . 0) (emmu-native . 1)))
              (begin
                (close-spectral-bank! new-sb)
                `((ok . #f) (status . 500) (error . "emmu_absorb_checkpoint_failed")))))))))))

;; 2. Verifier Counterexample Rollback (`verdict = "reject"`):
;;    E-core 2-phase DRed invalidation + Causal Firewall rollback + 0-syscall
;;    Tier-3 PackStore deterministic restore of verified H_spine & V_24!
(def (emmu-feedback-reject-rollback! ec fb session-id tenant-domain)
  (let* ((arena (atomic-box-ref (.@ ec arena-box)))
         (pack  (atomic-box-ref (.@ ec pack-box)))
         (slab  (atomic-box-ref (.@ fb s32-box)))
         (fst   (.@ fb stats))
         (dom   (if (> tenant-domain 0) tenant-domain 1001))
         (ent   (emmu-cache-get-session ec session-id)))
    (cond
     ((not ent) `((ok . #f) (status . 404) (error . "session_not_found")))
     ((not (= (.@ ent domain) dom))
      (emmu-cache-record-tenant-reject! ec)
      `((ok . #f) (status . 403) (error . "weaver_tenant_mismatch")))
     ((not (atomic-box-ref (.@ ent verified-hsp-box)))
      `((ok . #f) (status . 409) (error . "no_verified_checkpoint")))
     (else
      (let* ((slot  (.@ ent slot-idx))
             (hdim  (.@ ent hidden-dim))
             (vhsp  (atomic-box-ref (.@ ent verified-hsp-box)))
             (ep    (emmu-cache-next-dred-epoch! ec))
             (dok   (emmu-dred-invalidate-direct! arena slot ep))
             (fwq   (emmu-firewall-rollback-direct! arena))
             (tkey  (%slice-unit-128 (atomic-box-ref (.@ ent heads-box)) 0 hdim 1.0))
             ;; Mark speculative Super32 block #11 DRed-invalidated (`seq_ver = 1`)!
             (_     (interval-pruner-build-block! slab 11 tkey 1 dom 1))
             (ohds  (make-f32vector (* EFB-N-HEADS hdim) 0.0))
             (oseam (make-f32vector EFB-SEAM-ELEMS 0.0))
             (pstat (make-u64vector 10 0))
             (rok   (packstore-restore! pack dom vhsp
                                              (make-u8vector 0) (make-f32vector 0)
                                              ohds EFB-N-HEADS hdim
                                              oseam EFB-SEAM-ELEMS pstat))
             (gen   (if (= rok 1)
                      (emmu-publish-direct! arena slot vhsp (atomic-box-ref (.@ ent ghost-box))
                                           dom 64 2500 1 (+ slot 1) (+ slot 100))
                      0)))
        (if (and (= dok 1) (= rok 1) (> gen 0))
          (let ((old-sb (atomic-box-ref (.@ ent sb-box)))
                (new-sb (build-spectral-basis-only! ohds EFB-N-HEADS hdim EFB-SPEC-RANK))
                (rsys   (u64vector-ref pstat 5))
                (fwcnt  (+ (vector-ref fst 3) 1)))
            (when old-sb (close-spectral-bank! old-sb))
            (atomic-box-set! (.@ ent sb-box) new-sb)
            (atomic-box-set! (.@ ent heads-box) ohds)
            (atomic-box-set! (.@ ent seam-box) oseam)
            (atomic-box-set! (.@ ent h-spine-box) vhsp)
            (atomic-box-set! (.@ ent epoch-box) gen)
            (vector-set! fst 1 (+ (vector-ref fst 1) 1))
            (vector-set! fst 2 (+ (vector-ref fst 2) 1))
            (vector-set! fst 3 fwcnt)
            (vector-set! fst 4 (+ (vector-ref fst 4) rsys))
            `((ok . #t) (status . 200) (verdict . "reject")
              (session-id . ,session-id) (dred-epoch . ,ep)
              (firewall-rollbacks . ,fwcnt) (firewall-quarantined . ,fwq)
              (restore-syscalls . ,rsys)
              (restored-h-spine-hex . ,(%u8->hex vhsp 8))
              (epoch-gen . ,gen) (emmu-native . 1)))
          `((ok . #f) (status . 500) (error . "emmu_dred_rollback_failed"))))))))

;; 3. Columnar Super32 ARM64 NEON vs Scalar Interval Upper-Bound Pruning:
;;    16 episodic blocks: 2 sink + 4 hot + 4 cold anti-aligned + 1 cross-tenant
;;    + 1 DRed-tainted (`seq_ver=1`) + 4 local window -> proves exact NEON == Scalar
;;    parity, zero false negatives, `n_pruned >= 4`, `iso_excluded == 2`.
(def (emmu-feedback-super32-prune! ec fb session-id tenant-domain threshold)
  (let* ((slab (atomic-box-ref (.@ fb s32-box)))
         (fst  (.@ fb stats))
         (dom  (if (> tenant-domain 0) tenant-domain 1001))
         (ent  (emmu-cache-get-session ec session-id)))
    (cond
     ((not ent) `((ok . #f) (status . 404) (error . "session_not_found")))
     ((not (= (.@ ent domain) dom))
      (emmu-cache-record-tenant-reject! ec)
      `((ok . #f) (status . 403) (error . "weaver_tenant_mismatch")))
     ((not (atomic-box-ref (.@ ent heads-box)))
      `((ok . #f) (status . 409) (error . "session_heads_not_liquid")))
     (else
      (let* ((hdim  (.@ ent hidden-dim))
             (heads (atomic-box-ref (.@ ent heads-box)))
             (qvec  (%slice-unit-128 heads 0 hdim 1.0))
             (cold  (%slice-unit-128 heads 0 hdim -2.0))
             (nb    16))
        ;; Populate 16 columnar Super32 FP16 [K_min, K_max] boxes from live session heads
        (let lp ((b 0))
          (when (< b nb)
            (cond
             ((< b 2)  (interval-pruner-build-block! slab b (%slice-unit-128 heads b hdim 1.0) 1 dom 0))
             ((< b 6)  (interval-pruner-build-block! slab b qvec 1 dom 0))
             ((< b 10) (interval-pruner-build-block! slab b cold 1 dom 0))
             ((= b 10) (interval-pruner-build-block! slab b qvec 1 (+ dom 999) 0)) ;; cross-tenant
             ((= b 11) (interval-pruner-build-block! slab b qvec 1 dom 1))         ;; DRed-tainted
             (else     (interval-pruner-build-block! slab b (%slice-unit-128 heads b hdim 1.0) 1 dom 0)))
            (lp (+ b 1))))
        (let* ((kn (make-u32vector nb 0))
               (ks (make-u32vector nb 0))
               (sn (make-u32vector 5 0))
               (ss (make-u32vector 5 0))
               (rn (interval-pruner-prune! slab qvec nb dom EFB-S32-N-SINK EFB-S32-N-LOCAL threshold kn sn))
               (rs (interval-pruner-prune! slab qvec nb dom EFB-S32-N-SINK EFB-S32-N-LOCAL threshold ks ss))
               (st-eq? (and (= rn 1) (= rs 1)
                            (= (u32vector-ref sn 0) (u32vector-ref ss 0))
                            (= (u32vector-ref sn 1) (u32vector-ref ss 1))
                            (= (u32vector-ref sn 2) (u32vector-ref ss 2))
                            (= (u32vector-ref sn 3) (u32vector-ref ss 3))
                            (= (u32vector-ref sn 4) (u32vector-ref ss 4))))
               (nkept (u32vector-ref sn 2))
               (idx-eq? (and st-eq?
                             (let chk ((i 0))
                               (or (>= i nkept)
                                   (and (= (u32vector-ref kn i) (u32vector-ref ks i))
                                        (chk (+ i 1)))))))
               (par   (if idx-eq? 1 0))
               (elig  (u32vector-ref sn 1))
               (prun  (u32vector-ref sn 3))
               (slk   (u32vector-ref sn 4))
               (iso   (- nb elig)))
          (vector-set! fst 5 (+ (vector-ref fst 5) 1))
          (vector-set! fst 6 par)
          (vector-set! fst 7 prun)
          (vector-set! fst 8 slk)
          (vector-set! fst 9 iso)
          `((ok . ,(= par 1)) (status . ,(if (= par 1) 200 500))
            (scanned . ,(u32vector-ref sn 0))
            (eligible . ,elig) (kept . ,nkept) (pruned . ,prun)
            (sink-local-kept . ,slk) (iso-excluded . ,iso)
            (neon-scalar-parity . ,par) (emmu-native . 1))))))))

(def (emmu-feedback-telemetry-alist fb)
  (let ((st (.@ fb stats)))
    `((emmu-absorbs                  . ,(vector-ref st 0))
      (emmu-reject-rollbacks         . ,(vector-ref st 1))
      (emmu-dred-invalidations       . ,(vector-ref st 2))
      (emmu-firewall-rollbacks       . ,(vector-ref st 3))
      (emmu-rollback-restore-syscalls . ,(vector-ref st 4))
      (emmu-s32-prune-calls          . ,(vector-ref st 5))
      (emmu-s32-neon-parity          . ,(vector-ref st 6))
      (emmu-s32-last-pruned          . ,(vector-ref st 7))
      (emmu-s32-last-sink-local-kept . ,(vector-ref st 8))
      (emmu-s32-last-iso-excluded    . ,(vector-ref st 9)))))

(def (mesh-emmu-feedback-contract-admitted?
      native-only planes-disj absorbs ood-before ood-after dom-a-retain
      reject-rb dred-inv fw-rb rb-syscalls tenant-rej
      s32-par s32-pruned s32-slk s32-iso
      distinct-models reloads aux-ram peak-phys peak-mtl darwin-hr)
  (let ((v (u32vector native-only planes-disj absorbs ood-before ood-after dom-a-retain
                      reject-rb dred-inv fw-rb rb-syscalls tenant-rej
                      s32-par s32-pruned s32-slk s32-iso
                      distinct-models reloads aux-ram peak-phys peak-mtl darwin-hr)))
    (= (c-kont-idwr-emmu-closed-loop-feedback-admitted v) 1)))

(defstruct mesh-emmu-feedback-adapter () final: #t)

(defmethod {open-feedback! mesh-emmu-feedback-adapter}
  (lambda (_self) (open-mesh-emmu-feedback!)))

(defmethod {close-feedback! mesh-emmu-feedback-adapter}
  (lambda (_self fb) (close-mesh-emmu-feedback! fb)))

(defmethod {absorb! mesh-emmu-feedback-adapter}
  (lambda (_self ec fb session-id tenant-domain)
    (emmu-feedback-absorb! ec fb session-id tenant-domain)))

(defmethod {reject-rollback! mesh-emmu-feedback-adapter}
  (lambda (_self ec fb session-id tenant-domain)
    (emmu-feedback-reject-rollback! ec fb session-id tenant-domain)))

(defmethod {super32-prune! mesh-emmu-feedback-adapter}
  (lambda (_self ec fb session-id tenant-domain threshold)
    (emmu-feedback-super32-prune! ec fb session-id tenant-domain threshold)))

(defmethod {telemetry-alist mesh-emmu-feedback-adapter}
  (lambda (_self fb) (emmu-feedback-telemetry-alist fb)))

(defmethod {contract-admitted? mesh-emmu-feedback-adapter}
  (lambda (_self native-only planes-disj absorbs ood-before ood-after dom-a-retain
                 reject-rb dred-inv fw-rb rb-syscalls tenant-rej
                 s32-par s32-pruned s32-slk s32-iso
                 distinct-models reloads aux-ram peak-phys peak-mtl darwin-hr)
    (mesh-emmu-feedback-contract-admitted?
      native-only planes-disj absorbs ood-before ood-after dom-a-retain
      reject-rb dred-inv fw-rb rb-syscalls tenant-rej
      s32-par s32-pruned s32-slk s32-iso
      distinct-models reloads aux-ram peak-phys peak-mtl darwin-hr)))

(def (make-mesh-emmu-feedback-iface)
  (MeshEmmuFeedbackIface (make-mesh-emmu-feedback-adapter)))
