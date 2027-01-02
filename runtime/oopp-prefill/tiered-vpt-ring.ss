;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Standalone Semantic POO Policy for Tiered Mixed-Precision VPT
;;; Strata & Open N-Bank Disjoint Async Overlapped Mega-Wave Pipeline
;;; (`REQ-EMMU-70..71`, `runtime/oopp-prefill/tiered-vpt-ring.ss`).
;;;
;;; Strictly platform-agnostic & zero closed-cardinality naming:
;;;   - Strictly decoupled from low-level FFI bridges and HTTP serving layers.
;;;   - Parameterized POO prototype slots (zero hardcoded numeric suffixes).

(import :clan/poo/object
        (only-in "megawave-pyramid.ss"
                 MegaWavePyramidCurvePolicy.
                 plan-megawave-pyramid-schedule))

(export TieredVptPrecisionPolicy.
        MegawaveDisjointRingPolicy.
        plan-tiered-vpt-ring-execution)

(.def TieredVptPrecisionPolicy.
  hot-blk32-bytes: 18
  cold-blk32-bytes: 10
  min-hot-floor: 8
  hot-dtype-symbol: 'q4-k
  cold-dtype-symbol: 'q2-emmu
  .select-dtype:
    (lambda (pol is-slc-hot? audit-exact?)
      (if (or is-slc-hot? audit-exact?)
        (.@ pol hot-dtype-symbol)
        (.@ pol cold-dtype-symbol)))
  .saved-ram-bps:
    (lambda (pol n-experts n-hot audit-exact?)
      (let* ((hb (.@ pol hot-blk32-bytes))
             (cb (if audit-exact? hb (.@ pol cold-blk32-bytes)))
             (full (* n-experts hb))
             (eff (+ (* n-hot hb) (* (- n-experts n-hot) cb))))
        (if (<= full 0) 0 (quotient (* (- full eff) 10000) full)))))

(.def MegawaveDisjointRingPolicy.
  min-ring-banks: 2
  max-ring-banks: 4
  default-ring-banks: 2
  per-bank-ws-mib: 128
  min-headroom-mib: 4096
  .choose-ring-banks:
    (lambda (pol desired-banks live-avail-mib pressure-level)
      (let* ((lo (.@ pol min-ring-banks))
             (hi (.@ pol max-ring-banks))
             (ws (.@ pol per-bank-ws-mib))
             (hd (.@ pol min-headroom-mib))
             (req (min hi (max lo desired-banks))))
        (if (or (eq? pressure-level 'warn) (eq? pressure-level 'critical) (< live-avail-mib hd))
          lo
          (let lp ((nb req))
            (if (<= nb lo)
              lo
              (if (<= (* nb ws) (- live-avail-mib hd))
                nb
                (lp (- nb 1))))))))
  .overlap-admitted?:
    (lambda (pol ring-banks live-avail-mib pressure-level)
      (and (not (eq? pressure-level 'warn))
           (not (eq? pressure-level 'critical))
           (>= live-avail-mib (+ (.@ pol min-headroom-mib)
                                 (* ring-banks (.@ pol per-bank-ws-mib)))))))

(def (plan-tiered-vpt-ring-execution (prompt-tokens : :fixnum)
                                     (n-layers : :fixnum)
                                     (top-k : :fixnum)
                                     (n-experts : :fixnum)
                                     (n-hot-experts : :fixnum)
                                     (hidden-dim : :fixnum)
                                     (ffn-dim : :fixnum)
                                     (wave-surprisal-bps : :fixnum)
                                     (pinned-tokens : :fixnum)
                                     (desired-ring-banks : :fixnum)
                                     (audit-exact? : :boolean)
                                     (live-avail-mib : :fixnum)
                                     (pressure-level : :symbol)
                                     (wave-parity : :fixnum)
                                     (prec-pol TieredVptPrecisionPolicy.)
                                     (ring-pol MegawaveDisjointRingPolicy.)
                                     (pyr-pol MegaWavePyramidCurvePolicy.))
  (unless (and (> n-experts 0) (<= n-experts 512)
               (>= n-hot-experts (.@ prec-pol min-hot-floor))
               (<= n-hot-experts n-experts))
    (error "plan-tiered-vpt-ring-execution: invalid expert counts" n-experts n-hot-experts))
  (let* ((pyr (plan-megawave-pyramid-schedule
                prompt-tokens n-layers top-k n-experts hidden-dim ffn-dim
                wave-surprisal-bps pinned-tokens live-avail-mib pressure-level wave-parity pyr-pol))
         (nb  (.call MegawaveDisjointRingPolicy. .choose-ring-banks
                     ring-pol desired-ring-banks live-avail-mib pressure-level))
         (ov? (.call MegawaveDisjointRingPolicy. .overlap-admitted?
                     ring-pol nb live-avail-mib pressure-level))
         (hdt (.call TieredVptPrecisionPolicy. .select-dtype prec-pol #t audit-exact?))
         (cdt (.call TieredVptPrecisionPolicy. .select-dtype prec-pol #f audit-exact?))
         (sav (.call TieredVptPrecisionPolicy. .saved-ram-bps prec-pol n-experts n-hot-experts audit-exact?)))
    (.o pyramid-plan: pyr
        ring-banks: nb
        overlap-enabled?: ov?
        max-inflight-waves: (if ov? nb 1)
        hot-expert-dtype: hdt
        cold-expert-dtype: cdt
        ram-saved-bps: sav
        (audit-exact? := audit-exact?))))
