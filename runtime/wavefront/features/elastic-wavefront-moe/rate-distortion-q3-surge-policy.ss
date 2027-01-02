;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/rate-distortion-q3-surge-policy
;;; Feature:   `(wavefront +elastic-wavefront-moe)` — Rate-Distortion Optimal
;;;            Adaptive `Q3_NU32` / `Q2_0_OPT` Elastic Surge Partition, IEEE-754
;;;            `half2` Cubic Lloyd-Max `Q3_NU32` Decode & 2-Bit Top-Tag Isolation,
;;;            Single-Read Multi-Row Reuse Law, Calm Elastic-Surge GDN Prefix
;;;            Preservation, and Zero-Thrash Retained Surge Refresh (`RDQ-1..RDQ-5`).
;;;
;;; POO-composed directly on `[AdaptiveWaterfillQ2SpilloverPolicy.]`.
;;; Bound 1-to-1 with:
;;;   - Lean 4:  `dev/proofs/lean/BeyondTransformerEdvm/RateDistortionQ3SurgeAndGdnPrefixLaw.lean`
;;;   - CBMC:    `dev/proofs/cbmc/rate-distortion-q3-surge-and-gdn-prefix-c11/harness.c`
;;;   - C-ABI:   `DomainEquivalenceOracle.lean` (`kont_eq_rdq_*`)
;;;
;;; Strictly pure Gerbil Scheme (`< 230 LOC`, ZERO C/FFI, ZERO hardcoded RAM caps,
;;; ZERO hardcoded model names or domain keywords).

(import (only-in :clan/poo/object .def force-object)
        "./adaptive-waterfill-q2-policy.ss")

(export
  RateDistortionQ3SurgePolicy.
  +rdq-tier-none+
  +rdq-tier-q3-nu32+
  +rdq-tier-q2-0-opt+
  +rdq-q3-addr-tag+
  +rdq-q2-addr-tag+
  +rdq-addr-raw-mask+
  rdq-rate-distortion-tier-partition
  rdq-rate-distortion-tier-partition-packed
  rdq-q3-half2-magic-decode-offset
  rdq-q3-slice-kib
  rdq-addr-tag-admissible?
  rdq-single-read-mrow-weight-loads
  rdq-calm-surge-gdn-snapshot-admissible?
  rdq-recurrent-anchor-kv-coherent?
  rdq-retained-refresh-admissible?
  rdq-layer-replace-budget)

(declare (block) (standard-bindings) (extended-bindings))

(def +rdq-tier-none+     0)
(def +rdq-tier-q3-nu32+  1)
(def +rdq-tier-q2-0-opt+ 2)
(def +rdq-q3-addr-tag+   #x4000000000000000) ;; Bit 62: `Q3_NU32` (`14 B / 32 weights`, `15.59 dB` SQNR)
(def +rdq-q2-addr-tag+   #x8000000000000000) ;; Bit 63: `Q2_0_OPT` (`10 B / 32 weights`, tight-RAM fallback)
(def +rdq-addr-raw-mask+ #x3FFFFFFFFFFFFFFF) ;; Clears bits `62..63`

(.def (RateDistortionQ3SurgePolicy. self [AdaptiveWaterfillQ2SpilloverPolicy.])
  feature-name:                    'wavefront-rate-distortion-q3-surge-and-gdn-prefix
  implementation-name:             'rate-distortion-q3-nu32-cubic-surge-single-read-mrow-and-calm-gdn
  q3-nu32-cubic-half2-enabled?:    #t
  q3-nu32-cubic-warp-k:            0.0065
  q3-coverage-dominance-pct:       85
  single-read-split-mrow4?:        #t
  calm-surge-gdn-prefix-preserve?: #t
  retained-refresh-epoch-dedup?:   #t
  warm-retained-hysteresis-pct:    50)

(force-object RateDistortionQ3SurgePolicy.)

(def (%waterfill-dual-tier-with-core-min
       (comp-supported? : :boolean)
       (surge-extra-mib : :fixnum) (base-cap : :fixnum)
       (n-layers : :fixnum) (n-experts : :fixnum) (top-k : :fixnum)
       (q4-slice-kib : :fixnum) (comp-slice-kib : :fixnum)
       (ws-need : :fixnum) (half-core-min? : :boolean))
  (let* ((sm  (max 0 surge-extra-mib))
         (bc  (max 0 base-cap))
         (nl  (max 0 n-layers))
         (ne  (max 0 n-experts))
         (tk  (max 0 top-k))
         (q4s (max 0 q4-slice-kib))
         (cs  (max 0 comp-slice-kib))
         (ws  (max 0 ws-need))
         (rem (if (> ne bc) (- ne bc) 0))
         (q4l (* nl q4s))
         (cl  (* nl cs))
         (bud (* sm 1024)))
    (if (or (= sm 0) (= nl 0) (= rem 0) (= q4l 0) (= ws 0))
      (values 0 0)
      (let* ((q4-only (min rem (quotient bud q4l)))
             (want    (min rem ws)))
        (if (or (not comp-supported?) (= cl 0) (>= cl q4l) (<= want q4-only))
          (values (:- (min want q4-only) :fixnum) 0)
          (let* ((need-tk   (if (> tk bc) (- tk bc) 0))
                 (fbase     (if half-core-min?
                              (max need-tk (quotient q4-only 2))
                              (max need-tk (quotient q4-only 3))))
                 (q4-cmin   (min q4-only (min rem fbase)))
                 (rem-bud0  (- bud (* q4-cmin q4l)))
                 (c-at-cm   (min (- rem q4-cmin) (quotient rem-bud0 cl)))
                 (max-dual  (+ q4-cmin c-at-cm))
                 (target    (min want max-dual)))
            (if (<= target q4-only)
              (values (:- target :fixnum) 0)
              (let* ((diff   (- q4l cl))
                     (q4-opt (min q4-only (quotient (- bud (* target cl)) diff))))
                (values (:- q4-opt :fixnum)
                        (:- (- target q4-opt) :fixnum))))))))))

;; ── Law RDQ-1: Rate-Distortion Optimal Compressed Warm-Tail Tier Selection ──
;; Returns `(values comp-tier q4-cap comp-cap)` where:
;;   `0` = NONE (100% exact `Q4`), `1` = `Q3_NU32` (`14 B/32`), `2` = `Q2_0_OPT` (`10 B/32`).

(def (rdq-rate-distortion-tier-partition
       (q3-supported? : :boolean) (q2-supported? : :boolean)
       (surge-extra-mib : :fixnum) (base-cap : :fixnum)
       (n-layers : :fixnum) (n-experts : :fixnum) (top-k : :fixnum)
       (q4-slice-kib : :fixnum) (q3-slice-kib : :fixnum) (q2-slice-kib : :fixnum)
       (ws-need : :fixnum))
  (let* ((sm  (max 0 surge-extra-mib))
         (bc  (max 0 base-cap))
         (nl  (max 0 n-layers))
         (ne  (max 0 n-experts))
         (q4s (max 0 q4-slice-kib))
         (ws  (max 0 ws-need))
         (rem (if (> ne bc) (- ne bc) 0))
         (q4l (* nl q4s))
         (bud (* sm 1024)))
    (if (or (= sm 0) (= nl 0) (= rem 0) (= q4l 0) (= ws 0))
      (values 0 0 0)
      (let* ((q4-only (min rem (quotient bud q4l)))
             (want    (min rem ws)))
        (if (<= want q4-only)
          (values 0 (:- want :fixnum) 0)
          (let-values (((q4-3 c3)
                        (%waterfill-dual-tier-with-core-min
                          q3-supported? sm bc nl ne top-k q4-slice-kib q3-slice-kib ws #f))
                       ((q4-2 c2)
                        (%waterfill-dual-tier-with-core-min
                          q2-supported? sm bc nl ne top-k q4-slice-kib q2-slice-kib ws #t)))
            (let ((scov3 (+ q4-3 c3))
                  (cov3  (+ bc q4-3 c3))
                  (cov2  (+ bc q4-2 c2)))
              (cond
                ((and q3-supported? (> c3 0)
                      (or (>= scov3 want) (>= (* cov3 100) (* cov2 85))))
                 (values 1 q4-3 c3))
                ((and q2-supported? (> c2 0))
                 (values 2 q4-2 c2))
                ((and q3-supported? (> c3 0))
                 (values 1 q4-3 c3))
                (else
                 (values 0 (:- q4-only :fixnum) 0))))))))))

(def (rdq-rate-distortion-tier-partition-packed
       (q3-supported? : :boolean) (q2-supported? : :boolean)
       (surge-extra-mib : :fixnum) (base-cap : :fixnum)
       (n-layers : :fixnum) (n-experts : :fixnum) (top-k : :fixnum)
       (q4-slice-kib : :fixnum) (q3-slice-kib : :fixnum) (q2-slice-kib : :fixnum)
       (ws-need : :fixnum)) => :integer
  (let-values (((tier q4c cc)
                (rdq-rate-distortion-tier-partition
                  q3-supported? q2-supported? surge-extra-mib base-cap n-layers n-experts top-k
                  q4-slice-kib q3-slice-kib q2-slice-kib ws-need)))
    (+ (min 3 tier)
       (* (min 65535 q4c) 4)
       (* (min 65535 cc) 262144))))

;; ── Law RDQ-2: IEEE-754 `half2` `Q3_NU32` Magic-Bias Decode & 2-Bit Top-Tag ──

(def (rdq-q3-half2-magic-decode-offset (c : :fixnum)) => :fixnum
  (let ((bits (fx+ #x6400 (fx* 2 (fxmodulo (fxmax 0 c) 8)))))
    (fx- (fx+ (fx+ (fx- bits #x6400) 1024) 7) 1031)))

(def (rdq-q3-slice-kib (H : :fixnum) (ff-e : :fixnum)) => :fixnum
  (if (or (fx<= H 0) (fx<= ff-e 0)
          (not (fx= (fxand H 31) 0))
          (not (fx= (fxand ff-e 31) 0)))
    0
    (let* ((gu-b (* ff-e (quotient H 32) 14 2))
           (dn-b (* H (quotient ff-e 32) 14)))
      (:- (quotient (+ gu-b dn-b 1023) 1024) :fixnum))))

(def (rdq-addr-tag-admissible?
       (ag-nz? : :boolean) (au-nz? : :boolean)
       (tag-g : :fixnum) (tag-u : :fixnum)
       (floor-q16 : :fixnum)) => :boolean
  (let ((tg (fxmax 0 tag-g))
        (tu (fxmax 0 tag-u))
        (fl (fxmax 0 floor-q16)))
    (cond
      ((or (not ag-nz?) (not au-nz?) (fx>= tg 3) (fx>= tu 3) (not (fx= tg tu))) #f)
      ((fx>= fl 65536) (fx= tg 0))
      (else #t))))

;; ── Law RDQ-3: Single-Read Multi-Row Compressed Weight Loads ───────────────

(def (rdq-single-read-mrow-weight-loads (cnt : :fixnum)) => :fixnum
  (if (fx<= cnt 0) 0 1))

;; ── Law RDQ-4: Calm Elastic-Surge GDN Snapshot & Recurrent Anchor Coherence ─

(def (rdq-calm-surge-gdn-snapshot-admissible?
       (bp-tier : :fixnum) (inram-strided? : :boolean) (calm-surge-active? : :boolean)
       (os-prs : :fixnum) (os-swp : :fixnum)) => :boolean
  (let ((bp (fxmax 0 bp-tier))
        (pr (fxmax 0 os-prs))
        (sw (fxmax 0 os-swp)))
    (cond
      ((or (fx>= bp 2) (fx> pr 0) (fx> sw 0)) #f)
      ((fx= bp 0) #t)
      (else (or inram-strided? calm-surge-active?)))))

(def (rdq-recurrent-anchor-kv-coherent?
       (live-ok? : :boolean) (live-lcp : :fixnum) (slot-len : :fixnum)
       (has-rec? : :boolean) (oopp-compacted? : :boolean)
       (last-clean-pf-len : :fixnum) (cur-pos : :fixnum)) => :boolean
  (let ((ll (fxmax 0 live-lcp))
        (sl (fxmax 0 slot-len))
        (lc (fxmax 0 last-clean-pf-len))
        (cp (fxmax 0 cur-pos)))
    (cond
      ((fx= sl 0) #f)
      ((and live-ok? (fx<= sl ll)) #t)
      (else (and has-rec? (not oopp-compacted?) (fx<= sl lc) (fx<= sl cp))))))

;; ── Law RDQ-5: Zero-Thrash Epoch-Deduplicated Refresh & Layer Replace Cap ──

(def (rdq-retained-refresh-admissible?
       (obs-epoch : :fixnum) (last-refresh-epoch : :fixnum)
       (os-prs : :fixnum) (os-swp : :fixnum)) => :boolean
  (and (fx= (fxmax 0 os-prs) 0)
       (fx= (fxmax 0 os-swp) 0)
       (not (fx= (fxmax 0 obs-epoch) (fxmax 0 last-refresh-epoch)))))

(def (rdq-layer-replace-budget (cap : :fixnum)) => :fixnum
  (let ((c (fxmax 0 cap)))
    (if (fx= c 0)
      0
      (fxmin c (fxmax 2 (fxquotient c 4))))))
