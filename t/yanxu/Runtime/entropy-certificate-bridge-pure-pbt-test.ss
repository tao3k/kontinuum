;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure branch-complete PBT for Closed-Loop Entropy-to-Certificate Bridge
;;; (`runtime/wavefront/entropy-certificate-bridge.ss`).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/algorithms/certificate-morph-and-swap-guard-policy
        :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
        :tao3k/kontinuum/runtime/epistemic-attention/entropy-certificate-governor
        :tao3k/kontinuum/runtime/wavefront/holographic-moe-corouter
        :tao3k/kontinuum/runtime/wavefront/pre-wired-expert-slab-driver
        :tao3k/kontinuum/runtime/wavefront/entropy-certificate-bridge
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/turn-cert-observer
        :std/sync/atomic)

(export entropy-certificate-bridge-pure-pbt-test)

(def (%make-pure-holo-corouter)
  (make-holographic-moe-corouter
    #f #f 0 0 0 1 -1 -1 0 0 -1 0
    (make-u8vector 0) (make-u8vector 0) (make-u32vector 0)
    (vector) (make-hash-table) ZeroUlpExactCert. 1 #f #f #f
    0 0 0 0 0 #f -1 (make-u32vector 4 0)))

(def (%stat-ref stats k)
  (let ((p (assq k stats)))
    (and p (cdr p))))

(def entropy-certificate-bridge-pure-pbt-test
  (test-suite "Entropy-Certificate Bridge Pure PBT"

    (test-case "Caller ZeroUlpExact floor is strictly immutable across sustained calm waves"
      (let ((b (create-entropy-certificate-bridge caller-floor: ZeroUlpExactCert.)))
        (check (entropy-certificate-bridge? b) => #t)
        (let ((st0 (entropy-certificate-bridge-stats b)))
          (check (%stat-ref st0 'floor-cert) => 'zero-ulp-exact)
          (check (%stat-ref st0 'effective-cert) => 'zero-ulp-exact)
          (check (%stat-ref st0 'dual-parity?) => #t))
        ;; Four consecutive calm waves must NEVER weaken caller's ZeroUlpExact floor
        (do ((i 0 (fx+ i 1))) ((fx>= i 4))
          (let-values (((eff morphed?) (entropy-certificate-bridge-observe-wave! b #t 500 1000)))
            (check eff => +cert-rank-zero-ulp+)
            (check morphed? => #f)))
        (let ((st (entropy-certificate-bridge-stats b)))
          (check (%stat-ref st 'waves-observed) => 4)
          (check (%stat-ref st 'morph-count) => 0)
          (check (%stat-ref st 'relax-count) => 0)
          (check (%stat-ref st 'tighten-count) => 0)
          (check (%stat-ref st 'effective-cert) => 'zero-ulp-exact)
          (check (%stat-ref st 'dual-parity?) => #t))))

    (test-case "Asymmetric hysteresis: 2-dwell downward relaxation vs 0-wave snap-back on spike, margin, or stale"
      (let* ((holo (begin (%make-pure-holo-corouter)))
             (b    (create-entropy-certificate-bridge caller-floor: BoundedKlCert. holo-opt: holo)))
        (check (%stat-ref (entropy-certificate-bridge-stats b) 'floor-cert) => 'bounded-kl)
        ;; Waves 1 & 2 calm: dwell accumulates 0 -> 1 -> 2, MUST NOT relax prematurely!
        (let-values (((eff1 m1) (entropy-certificate-bridge-observe-wave! b #t 500 1000)))
          (check eff1 => +cert-rank-zero-ulp+)
          (check m1 => #f)
          ;; Zero-shadow CertBridge: observe-wave! must not mutate the idle shadow governor
          (check (%stat-ref (entropy-cert-governor-stats (entropy-certificate-bridge-governor b)) 'last-raw-h-bits)
                 => +entropy-cert-default-h-hi-bits+))
        (let-values (((eff2 m2) (entropy-certificate-bridge-observe-wave! b #t 500 1000)))
          (check eff2 => +cert-rank-zero-ulp+)
          (check m2 => #f))
        ;; Wave 3 calm: pre-wave dwell=2 >= min-dwell(2) -> relaxes ZeroUlp (2) -> Argmax (1)
        (let-values (((eff3 m3) (entropy-certificate-bridge-observe-wave! b #t 500 1000)))
          (check eff3 => +cert-rank-argmax+)
          (check m3 => #t)
          (check (cert-strictness-rank (holographic-moe-corouter-certificate holo)) => +cert-rank-argmax+)
          (check (%stat-ref (entropy-certificate-bridge-stats b) 'dual-parity?) => #t))
        (check (%stat-ref (entropy-certificate-bridge-stats b) 'effective-cert) => 'argmax-invariant)
        ;; Waves 4, 5, 6 calm: dwell 0 -> 1 -> 2 -> relaxes Argmax (1) -> BoundedKl (0)
        (let-values (((eff4 m4) (entropy-certificate-bridge-observe-wave! b #t 500 1000)))
          (check eff4 => +cert-rank-argmax+)
          (check m4 => #f))
        (let-values (((eff5 m5) (entropy-certificate-bridge-observe-wave! b #t 500 1000)))
          (check eff5 => +cert-rank-argmax+)
          (check m5 => #f))
        (let-values (((eff6 m6) (entropy-certificate-bridge-observe-wave! b #t 500 1000)))
          (check eff6 => +cert-rank-bounded-kl+)
          (check m6 => #t)
          (check (cert-strictness-rank (holographic-moe-corouter-certificate holo)) => +cert-rank-bounded-kl+))
        (let ((st6 (entropy-certificate-bridge-stats b)))
          (check (%stat-ref st6 'effective-cert) => 'bounded-kl)
          (check (%stat-ref st6 'relax-count) => 2)
          (check (%stat-ref st6 'tighten-count) => 0)
          (check (%stat-ref st6 'morph-count) => 2)
          (check (%stat-ref st6 'dual-parity?) => #t))
        ;; Wave 7: narrow logit margin (< 250 milli) under calm entropy immediately snaps to ZeroUlp & counts margin-snaps
        (let-values (((eff7 m7) (entropy-certificate-bridge-observe-wave! b #t 500 100)))
          (check eff7 => +cert-rank-zero-ulp+)
          (check m7 => #t)
          (check (cert-strictness-rank (holographic-moe-corouter-certificate holo)) => +cert-rank-zero-ulp+)
          (check (%stat-ref (entropy-certificate-bridge-stats b) 'dual-parity?) => #t))
        ;; Negative h-mbits still snaps safely while leaving shadow governor untouched
        (entropy-certificate-bridge-observe-wave! b #t -5 1000)
        (check (%stat-ref (entropy-cert-governor-stats (entropy-certificate-bridge-governor b)) 'last-raw-h-bits)
               => +entropy-cert-default-h-hi-bits+)
        (let ((st7 (entropy-certificate-bridge-stats b)))
          (check (%stat-ref st7 'margin-snaps) => 1)
          (check (%stat-ref st7 'tighten-count) => 1)
          (check (%stat-ref st7 'morph-count) => 3))
        ;; Relax once to Argmax (3 calm waves), then verify surprisal spike (h > 3500) snaps immediately without incrementing margin-snaps
        (entropy-certificate-bridge-observe-wave! b #t 500 1000)
        (entropy-certificate-bridge-observe-wave! b #t 500 1000)
        (let-values (((eff10 m10) (entropy-certificate-bridge-observe-wave! b #t 500 1000)))
          (check eff10 => +cert-rank-argmax+)
          (check m10 => #t))
        (let-values (((eff11 m11) (entropy-certificate-bridge-observe-wave! b #t 3600 100)))
          (check eff11 => +cert-rank-zero-ulp+)
          (check m11 => #t))
        (check (%stat-ref (entropy-certificate-bridge-stats b) 'margin-snaps) => 1)
        ;; Relax to Argmax, then verify stale reading (`fresh? = #f`) snaps back to ZeroUlp
        (entropy-certificate-bridge-observe-wave! b #t 500 1000)
        (entropy-certificate-bridge-observe-wave! b #t 500 1000)
        (entropy-certificate-bridge-observe-wave! b #t 500 1000)
        (let-values (((eff-st m-st) (entropy-certificate-bridge-observe-wave! b #f 500 1000)))
          (check eff-st => +cert-rank-zero-ulp+)
          (check m-st => #t))
        ;; Relax to Argmax, then reset! restores ZeroUlpExact and calm-dwell=0
        (entropy-certificate-bridge-observe-wave! b #t 500 1000)
        (entropy-certificate-bridge-observe-wave! b #t 500 1000)
        (entropy-certificate-bridge-observe-wave! b #t 500 1000)
        (entropy-certificate-bridge-reset! b)
        (let ((str (entropy-certificate-bridge-stats b)))
          (check (%stat-ref str 'eff-rank) => +cert-rank-zero-ulp+)
          (check (%stat-ref str 'gov-rank) => +cert-rank-zero-ulp+)
          (check (%stat-ref str 'calm-dwell) => 0)
          (check (%stat-ref str 'tape-promos) => 0))))

    (test-case "POO EntropyCertificateBridge. facade slots & Argmax floor clamping"
      (check (.@ EntropyCertificateBridge. role) => 'closed-loop-entropy-certificate-morph-bridge)
      (let* ((mk  (.@ EntropyCertificateBridge. create))
             (obs (.@ EntropyCertificateBridge. observe-wave!))
             (rst (.@ EntropyCertificateBridge. reset!))
             (sts (.@ EntropyCertificateBridge. stats))
             (b   (mk caller-floor: ArgmaxInvariantCert.)))
        ;; 6 calm waves clamp strictly at ArgmaxInvariant (rank=1), never dropping to BoundedKl (0)
        (do ((i 0 (fx+ i 1))) ((fx>= i 6))
          (obs b #t 400 1000))
        (let ((s1 (sts b)))
          (check (%stat-ref s1 'floor-cert) => 'argmax-invariant)
          (check (%stat-ref s1 'eff-rank) => +cert-rank-argmax+)
          (check (%stat-ref s1 'effective-cert) => 'argmax-invariant))
        (rst b)
        (check (%stat-ref (sts b) 'eff-rank) => +cert-rank-zero-ulp+)))

    (test-case "Pre-wired expert slab driver relaxes to BoundedKl on calm waves and snaps fail-closed on narrow margin, surprisal spike, or negative entropy"
      (let* ((pdrv-bkl (pre-wired-expert-slab-driver-create #f #f ""))
             (b-bkl    (create-entropy-certificate-bridge
                         caller-floor: BoundedKlCert.
                         slab-drv-opt: pdrv-bkl))
             (pdrv-zul (pre-wired-expert-slab-driver-create #f #f ""))
             (b-zul    (create-entropy-certificate-bridge
                         caller-floor: ZeroUlpExactCert.
                         slab-drv-opt: pdrv-zul)))
        ;; Reset fails closed to ZeroUlpExact
        (entropy-certificate-bridge-reset! b-bkl)
        (check (pre-wired-expert-slab-driver-cert-kind pdrv-bkl) => 'zero-ulp-exact)
        ;; 6 calm waves relax slab driver through ArgmaxInvariant down to BoundedKl
        (do ((i 0 (fx+ i 1))) ((fx>= i 6))
          (entropy-certificate-bridge-observe-wave! b-bkl #t 400 1000))
        (check (pre-wired-expert-slab-driver-cert-kind pdrv-bkl) => 'bounded-kl)
        ;; Narrow logit margin (< 250) snaps immediately fail-closed to ZeroUlpExact
        (entropy-certificate-bridge-observe-wave! b-bkl #t 500 100)
        (check (pre-wired-expert-slab-driver-cert-kind pdrv-bkl) => 'zero-ulp-exact)
        ;; Calm recovery (6 calm waves) relaxes slab driver back to BoundedKl
        (do ((i 0 (fx+ i 1))) ((fx>= i 6))
          (entropy-certificate-bridge-observe-wave! b-bkl #t 400 1000))
        (check (pre-wired-expert-slab-driver-cert-kind pdrv-bkl) => 'bounded-kl)
        ;; Negative fresh entropy reading snaps fail-closed to ZeroUlpExact
        (entropy-certificate-bridge-observe-wave! b-bkl #t -1 1000)
        (check (pre-wired-expert-slab-driver-cert-kind pdrv-bkl) => 'zero-ulp-exact)
        ;; Calm recovery returns slab driver to BoundedKl
        (do ((i 0 (fx+ i 1))) ((fx>= i 6))
          (entropy-certificate-bridge-observe-wave! b-bkl #t 400 1000))
        (check (pre-wired-expert-slab-driver-cert-kind pdrv-bkl) => 'bounded-kl)
        ;; Genuine high-surprisal spike (> 3500 mbits) snaps slab driver to ZeroUlpExact
        (entropy-certificate-bridge-observe-wave! b-bkl #t 3600 1000)
        (check (pre-wired-expert-slab-driver-cert-kind pdrv-bkl) => 'zero-ulp-exact)
        ;; ZeroUlp caller floor pins slab driver strictly at ZeroUlpExact across calm waves
        (entropy-certificate-bridge-reset! b-zul)
        (do ((i 0 (fx+ i 1))) ((fx>= i 6))
          (entropy-certificate-bridge-observe-wave! b-zul #t 400 1000))
        (check (pre-wired-expert-slab-driver-cert-kind pdrv-zul) => 'zero-ulp-exact)
        ;; ArgmaxInvariant caller floor clamps calm waves at ArgmaxInvariant and snaps on spikes
        (let* ((pdrv-amx (pre-wired-expert-slab-driver-create #f #f ""))
               (b-amx    (create-entropy-certificate-bridge
                           caller-floor: ArgmaxInvariantCert.
                           slab-drv-opt: pdrv-amx)))
          (entropy-certificate-bridge-reset! b-amx)
          (check (pre-wired-expert-slab-driver-cert-kind pdrv-amx) => 'zero-ulp-exact)
          (do ((i 0 (fx+ i 1))) ((fx>= i 6))
            (entropy-certificate-bridge-observe-wave! b-amx #t 400 1000))
          (check (pre-wired-expert-slab-driver-cert-kind pdrv-amx) => 'argmax-invariant)
          (entropy-certificate-bridge-observe-wave! b-amx #t 3600 1000)
          (check (pre-wired-expert-slab-driver-cert-kind pdrv-amx) => 'zero-ulp-exact))))

    (test-case "Async-deferred certificate reset preserves single-owner safety, span-before-reset order, and once-only think-close"
      (let* ((pdrv (pre-wired-expert-slab-driver-create #f #f ""))
             (b    (create-entropy-certificate-bridge
                     caller-floor: BoundedKlCert.
                     span-guard-cert: ZeroUlpExactCert.
                     initial-protected-span?: #t
                     asym-root-exact?: #t
                     slab-drv-opt: pdrv))
             (cb-box  (make-atomic-box b))
             (ac-box  (make-atomic-box BoundedKlCert.))
             (obs     (create-turn-cert-observer #t #t #t cb-box ac-box)))
        (entropy-certificate-bridge-reset! b ArgmaxInvariantCert.)
        (check (pre-wired-expert-slab-driver-cert-kind pdrv) => 'argmax-invariant)
        (entropy-certificate-bridge-set-async-deferred! b #t)
        ;; Stage 3 think-close while async-deferred = #t must NOT mutate `b` or `pdrv` directly.
        (turn-cert-observer-on-think-close! obs)
        (check (pre-wired-expert-slab-driver-cert-kind pdrv) => 'argmax-invariant)
        (check (%stat-ref (entropy-certificate-bridge-stats b) 'protected-span?) => #t)
        ;; Stage 1 sole-owner drain applies `pending-span = #f` strictly BEFORE `pending-reset = BoundedKl`.
        (entropy-certificate-bridge-drain-deferred! b)
        (check (%stat-ref (entropy-certificate-bridge-stats b) 'protected-span?) => #f)
        (check (%stat-ref (entropy-certificate-bridge-stats b) 'eff-rank) => 0)
        (check (pre-wired-expert-slab-driver-cert-kind pdrv) => 'bounded-kl)
        ;; Second call to `turn-cert-observer-on-think-close!` is strictly idempotent (0 duplicate resets).
        (let ((syncs-before (%stat-ref (entropy-certificate-bridge-stats b) 'slab-sync-count)))
          (turn-cert-observer-on-think-close! obs)
          (entropy-certificate-bridge-drain-deferred! b)
          (check (%stat-ref (entropy-certificate-bridge-stats b) 'slab-sync-count) => syncs-before))
        (entropy-certificate-bridge-set-async-deferred! b #f)))))
