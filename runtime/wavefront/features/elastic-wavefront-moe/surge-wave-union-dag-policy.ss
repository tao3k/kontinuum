;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/surge-wave-union-dag-policy
;;; Feature:   `(wavefront +elastic-wavefront-moe)` — Surge Wave-Union Parity,
;;;            Concurrent DAG Barrier Elision, Mid-Turn Zero-NVMe Tier-2 to Surge
;;;            Blit Promotion, Calm Working-Set Surge Sizing, and Partial-Surge
;;;            Anti-Cliff Governance (`SWU-1..SWU-5`).
;;;
;;; POO-composed directly on `[ElasticSurgeDflashAndMtpWidthPolicy.]` (extending
;;; `SurgeRefreshAndMtpWavePolicy.` -> `SessionOntologySurgePolicy.` ->
;;; `AdaptiveElasticResidencyPolicy.` -> `LumiBoundedResidencyContract.` ->
;;; `ShannonSourceChannelContractMixin.`).
;;;
;;; Bound 1-to-1 with:
;;;   - Lean 4:  `dev/proofs/lean/BeyondTransformerEdvm/SurgeWaveUnionDagAndMidturnBlitLaw.lean`
;;;   - CBMC:    `dev/proofs/cbmc/surge-wave-union-dag-blit-c11/harness.c`
;;;   - C-ABI:   `DomainEquivalenceOracle.lean` (`kont_eq_swu_*`)
;;;
;;; Strictly pure Gerbil Scheme (`< 200 LOC`, ZERO C/FFI, ZERO hardcoded RAM caps,
;;; ZERO hardcoded model names or domain keywords).

(import (only-in :clan/poo/object .def force-object)
        "./elastic-surge-dflash-policy.ss")

(export
  SurgeWaveUnionDagPolicy.
  swu-coalesced-spec-floor-q16
  swu-surge-spec-union-cap
  swu-surge-lmhead-tail-fuse-admissible?
  swu-surge-concurrent-dag-admissible?
  swu-midturn-t2-blit-action
  swu-working-set-surge-target
  swu-partial-surge-cert-override-admissible?
  swu-partial-surge-cert-next-state
  swu-partial-surge-cert-next-packed)

(declare (block) (standard-bindings) (extended-bindings))

(.def (SurgeWaveUnionDagPolicy. self [ElasticSurgeDflashAndMtpWidthPolicy.])
  feature-name:                    'wavefront-surge-wave-union-dag-and-midturn-blit
  implementation-name:             'surge-coalesced-union-cap-concurrent-dag-midturn-t2-blit
  spec-working-set-pct:            50
  b1-working-set-pct:              40
  midturn-max-blits-per-wave:      4
  midturn-max-replace-per-wave:    2
  zero-nvme-midturn-blit?:         #t
  svx-hard-fence-concurrent-dag?:  #t)

(force-object SurgeWaveUnionDagPolicy.)

;; ── Law SWU-1: Surge Coalesced Spec Floor, Union Cap & LM-Head Tail Fusion ──

(def (swu-coalesced-spec-floor-q16
       (cert-rank : :fixnum) (res-floor-q16 : :fixnum)
       (batch : :fixnum) (surge-1cb? : :boolean)) => :fixnum
  (let ((rk (fxmax 0 cert-rank))
        (rf (fxmax 0 res-floor-q16))
        (b  (fxmax 0 batch)))
    (cond
      ((or (fx> b 16) (fx>= rk 2) (fx>= rf 65536)) 65536)
      (surge-1cb?
       (if (or (fx>= b 2) (and (fx= rk 0) (fx< rf 52429)))
         39322
         (fxmax 52429 (fxmin 65536 rf))))
      (else
       (fxmax 39322 (fxmin 65536 rf))))))

(def (swu-surge-spec-union-cap
       (surge-1cb? : :boolean)
       (fl-spec-q16 : :fixnum) (batch : :fixnum) (top-k : :fixnum)
       (eff-cap : :fixnum) (n-experts : :fixnum) (cap-pct : :fixnum)) => :fixnum
  (if (or (not surge-1cb?)
          (fx>= fl-spec-q16 65536)
          (fx< batch 2) (fx> batch 16)
          (fx<= top-k 0) (fx<= eff-cap 0)
          (fx<= n-experts 0) (fx<= cap-pct 0))
    0
    (let* ((eff-pct  (fxmax 100 (fxmin 300 cap-pct)))
           (raw-cap  (fxquotient (fx+ (fx* top-k eff-pct) 99) 100))
           (min-cap  (fx+ top-k (if (fx>= top-k 4) 2 1)))
           (b-step   (fxquotient (fx+ top-k 3) 4))
           (b-budget (fx+ top-k (fx* (fx- batch 1) b-step)))
           (bounded  (fxmax min-cap (fxmin raw-cap b-budget)))
           (lim-eff  (fxmin bounded (fxmin eff-cap n-experts))))
      (fxmin 255 lim-eff))))

(def (swu-surge-lmhead-tail-fuse-admissible?
       (batch : :fixnum) (cap : :fixnum) (n-experts : :fixnum)
       (surge-1cb? : :boolean) (full-mode? : :boolean) (consec-clean : :fixnum)) => :boolean
  (or (fx= batch 1)
      (and (fx> n-experts 0) (fx>= cap n-experts))
      (and surge-1cb?
           (fx>= batch 1) (fx<= batch 16)
           (or full-mode? (fx>= consec-clean 1)))))

;; ── Law SWU-2: Surge Single-CB Concurrent DAG Admission ─────────────────────

(def (swu-surge-concurrent-dag-admissible?
       (dag-enabled? : :boolean) (ok-tpl? : :boolean)
       (batch : :fixnum) (cap : :fixnum) (n-experts : :fixnum)
       (surge-1cb? : :boolean)) => :boolean
  (and dag-enabled?
       ok-tpl?
       (fx>= batch 1) (fx<= batch 16)
       (or (and (fx> n-experts 0) (fx>= cap n-experts))
           surge-1cb?)))

;; ── Law SWU-3: Mid-Turn Zero-NVMe Tier-2 -> Surge Online Blit Promotion ─────
;; Returns: `0` = NOOP, `1` = BLIT_FREE_SLOT, `2` = BLIT_REPLACE_COLD.

(def (swu-midturn-t2-blit-action
       (slab-closed? : :boolean) (is-prefill? : :boolean)
       (in-tier1? : :boolean) (in-surge? : :boolean) (t2-inflight? : :boolean)
       (batch : :fixnum) (pressure-level : :fixnum) (swapout-pps : :fixnum)
       (surge-cap : :fixnum) (surge-live : :fixnum)
       (t2-slot : :fixnum) (stage-cap : :fixnum)
       (t2-gpu-ep : :fixnum) (comp-ep : :fixnum)
       (wave-blits : :fixnum) (max-wave-blits : :fixnum)
       (cand-aff : :fixnum) (vic-aff : :fixnum) (hyst-pct : :fixnum)) => :fixnum
  (let ((sc (fxmax 0 surge-cap))
        (sl (fxmax 0 surge-live))
        (wb (fxmax 0 wave-blits))
        (mb (fxmax 0 max-wave-blits))
        (ca (max 0 cand-aff))
        (va (max 0 vic-aff))
        (hy (max 0 hyst-pct)))
    (cond
      ((or slab-closed? is-prefill? in-tier1? in-surge? t2-inflight?
           (fx< batch 1) (fx> batch 8)
           (fx> pressure-level 0) (fx> swapout-pps 0)
           (fx<= sc 0) (fx< t2-slot 0) (fx>= t2-slot stage-cap)
           (fx< comp-ep t2-gpu-ep)
           (fx>= wb mb))
       0)
      ((fx< sl sc) 1)
      ((and (fx>= sc 8)
            (fx< wb (fxmin 2 mb))
            (> ca 0)
            (>= (* ca 100) (* va (+ 100 hy))))
       2)
      (else 0))))

;; ── Law SWU-4: Calm-Host Working-Set Surge Target (Bounded by OEH-1 scap) ───

(def (swu-working-set-surge-target
       (scap : :fixnum) (base-cap : :fixnum) (n-experts : :fixnum)
       (top-k : :fixnum) (observed-max-c : :fixnum)
       (has-spec-drafter? : :boolean)) => :fixnum
  (let ((sc (max 0 scap))
        (bc (max 0 base-cap))
        (ne (max 0 n-experts))
        (tk (max 0 top-k))
        (ob (max 0 observed-max-c)))
    (if (or (= sc 0) (= ob 0))
      0
      (let* ((k-min    (if (= tk 0) 1 tk))
             (ws-pct   (if has-spec-drafter? 50 40))
             (ws-floor (quotient (+ (* ne ws-pct) 99) 100))
             (ws-extra (if (< bc ws-floor) (- ws-floor bc) 0))
             (obs-need (+ ob (* k-min 2)))
             (k-ws     (* k-min 4))
             (target   (max obs-need (max k-ws ws-extra))))
        (:- (min sc target) :fixnum)))))

;; ── Law SWU-5: Partial-Surge Asymmetric Prose Certificate Anti-Cliff ────────

(def (swu-partial-surge-cert-override-admissible?
       (asym-root-exact? : :boolean) (partial-surge? : :boolean)
       (in-protected-span? : :boolean) (caller-floor-rank : :fixnum)) => :boolean
  (and asym-root-exact?
       partial-surge?
       (not in-protected-span?)
       (fx< (fxmax 0 caller-floor-rank) 2)))

(def (swu-partial-surge-cert-next-state
       (cur-gov-rank : :fixnum) (caller-floor-rank : :fixnum)
       (calm-dwell : :fixnum) (fresh? : :boolean)
       (h-mbits : :fixnum) (margin-milli : :fixnum))
  (let ((c  (fxmax 0 (fxmin 2 cur-gov-rank)))
        (f  (fxmax 0 (fxmin 2 caller-floor-rank)))
        (dw (fxmax 0 calm-dwell)))
    (cond
      ((or (not fresh?) (fx< h-mbits 0))
       (values 2 2 0))
      ((or (fx> h-mbits 3500) (fx< margin-milli 250))
       (let ((tgt (fxmax f 1)))
         (values tgt tgt 0)))
      ((fx> h-mbits 2500)
       (if (and (fx= c 2) (fx<= (fx+ h-mbits 250) 3500))
         (if (fx>= dw 1)
           (let ((tgt (fxmax f 1))) (values tgt tgt 0))
           (values 2 2 (fx+ dw 1)))
         (let ((tgt (fxmax f c))) (values tgt tgt 0))))
      (else
       (cond
         ((fx<= c f)
          (values f f (fx+ dw 1)))
         ((or (and (fx>= c 2) (fx<= (fx+ h-mbits 250) 3500))
              (and (fx< c 2) (fx<= (fx+ h-mbits 250) 2500)))
          (if (fx>= dw 1)
            (let ((nxt (fxmax f (fx- c 1)))) (values nxt nxt 0))
            (values c (fxmax f c) (fx+ dw 1))))
         (else
          (values c (fxmax f c) 0)))))))

(def (swu-partial-surge-cert-next-packed
       (asym-root-exact? : :boolean) (partial-surge? : :boolean)
       (in-protected-span? : :boolean) (fresh? : :boolean)
       (cur-gov-rank : :fixnum) (caller-floor-rank : :fixnum)
       (calm-dwell : :fixnum) (h-mbits : :fixnum) (margin-milli : :fixnum)) => :fixnum
  (if (not (swu-partial-surge-cert-override-admissible?
             asym-root-exact? partial-surge? in-protected-span? caller-floor-rank))
    65535
    (let-values (((ng ne nd)
                  (swu-partial-surge-cert-next-state
                    cur-gov-rank caller-floor-rank calm-dwell fresh? h-mbits margin-milli)))
      (fx+ ng (fx+ (fx* ne 4) (fx* (fxmin 255 nd) 16))))))
