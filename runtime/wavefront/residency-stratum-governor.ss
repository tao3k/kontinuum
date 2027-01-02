;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/wavefront/residency-stratum-governor
;;;
;;; Sibling Fail-Closed Residency Contract Verifier &
;;; Over-RAM SSD-I/O Roofline Prefill Governor
;;; for `pre-wired-expert-slab-driver`.
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO `std/` additions, ZERO `Chat`/`Live` naming.

(import (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-os-detailed-memory-telemetry
                 host-memory-telemetry-total-ram-mib
                 host-memory-telemetry-effective-avail-mib
                 host-memory-telemetry-gpu-working-set-cap-mib
                 host-memory-telemetry-kernel-pressure-level
                 host-memory-telemetry-swapout-pages-per-s)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability
                 host-console-error-port)
        (only-in :tao3k/kontinuum/std/algorithms/expert-slab-single-cb-and-cold-boot-policy
                 bounded-kl-effective-k-min)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/residency-stratum-policy
                 WavefrontResidencyStratumPolicy.
                 current-wavefront-strict-residency-contract?
                 wavefront-residency-contract-verdict
                 wavefront-over-ram-regime?
                 wavefront-adaptive-over-ram-regime?
                 wavefront-thermodynamic-stratum-inram-working-set-mib
                 wavefront-thermodynamic-stratum-over-ram-regime?
                 wavefront-inram-clean-mmap-admissible?
                 wavefront-over-ram-prefill-cold-cap
                 wavefront-over-ram-prefill-batch-cold-cap
                 wavefront-over-ram-prefill-compact-safe?
                 overram-shortlist-cold-cap
                 wavefront-over-ram-ssd-read-mib
                 wavefront-over-ram-ssd-wall-ms)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/lumi-bounded-residency-policy
                 resolve-active-lumi-rss-budget-mib
                 lumi-bounded-rss-plan
                 lumi-residency-plan-allow-inram?)
        "gguf-mmap-store.ss"
        "device-program.ss"
        "expert-slab-hot-reload.ss"
        "expert-slab-split-ind.ss"
        "pre-wired-transient-staging.ss"
        "pre-wired-split-moe-ops.ss"
        "pre-wired-grouped-gemm-dispatch.ss"
        "pre-wired-inram-strided.ss")

(export
  (struct-out pre-wired-residency-stratum-ctx)
  pre-wired-finalize-residency-stratum!
  overram-prefill-bulk-row-has-deficit?
  pre-wired-overram-prefill-compact!
  pre-wired-residency-stratum-close!
  pre-wired-residency-stratum-stats)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct pre-wired-residency-stratum-ctx
  ((fp-certified?        : :boolean)
   (fp-verdict           : :symbol)
   (ind-ready?           : :boolean)
   (grouped-gemm-ready?  : :boolean)
   (gated-rec-ready?     : :boolean)
   (missing-psos         : :list)
   (over-ram?            : :boolean)
   (model-file-mib       : :fixnum)
   (host-ram-mib         : :fixnum)
   (prefill-cold-cap     : :fixnum)
   (compact-waves        : :fixnum)
   (compact-pruned-rows  : :fixnum)
   (inram-strided        : :t))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#pre-wired-residency-stratum-ctx)

(def (%expected-ind-gu-name (sp? : :boolean) (gt : :fixnum))
  (if sp?
    (case gt ((2) "mg_moe_gu_split_ind_q4_0") ((8) "mg_moe_gu_split_ind_q8_0")
             ((12) "mg_moe_gu_split_ind_q4_k") ((13) "mg_moe_gu_split_ind_q5_k")
             ((23) "mg_moe_gu_split_ind_iq4xs") (else #f))
    (case gt ((2) "mg_moe_gu_ind_q4_0") ((12) "mg_moe_gu_ind_q4_k") (else #f))))

(def (%expected-ind-dn-name (dt : :fixnum))
  (case dt ((2) "mg_moe_down_ind_q4_0") ((6) "mg_moe_down_ind_q5_0")
           ((8) "mg_moe_down_ind_q8_0") ((12) "mg_moe_down_ind_q4_k")
           ((13) "mg_moe_down_ind_q5_k") ((14) "mg_moe_down_ind_q6_k")
           ((23) "mg_moe_down_ind_iq4xs") (else #f)))

(def (%expected-gg-gu-name (sp? : :boolean) (gt : :fixnum))
  (if sp?
    (case gt ((2) "mg_moe_gu_split_camx_wave_q4_0") ((8) "mg_moe_gu_split_camx_wave_q8_0")
             ((12) "mg_moe_gu_split_camx_wave_q4_k") ((13) "mg_moe_gu_split_camx_wave_q5_k")
             ((23) "mg_moe_gu_split_camx_wave_iq4xs") (else #f))
    (case gt ((2) "mg_moe_gu_camx_wave_q4_0") ((12) "mg_moe_gu_camx_wave_q4_k") (else #f))))

(def (%expected-gg-dn-name (dt : :fixnum))
  (case dt ((2) "mg_moe_dn_camx_wave_q4_0") ((6) "mg_moe_dn_camx_wave_q5_0")
           ((8) "mg_moe_dn_camx_wave_q8_0") ((12) "mg_moe_dn_camx_wave_q4_k")
           ((13) "mg_moe_dn_camx_wave_q5_k") ((14) "mg_moe_dn_camx_wave_q6_k")
           ((23) "mg_moe_dn_camx_wave_iq4xs") (else #f)))

(def (%add-unique (x : :string) (xs : :list))
  (if (member x xs) xs (cons x xs)))

(def (%diagnose-missing-residency-psos
       prog (nl : :fixnum) (lays : :vector)
       (split?-fn : :procedure) (gu-t-fn : :procedure) (dn-t-fn : :procedure))
  (let ((has-rec? (and (gpu-prog-has-recurrent? prog) #t))
        (has-ple? (and (gpu-prog-has-ple? prog) #t))
        (ind-req? #t)
        (gg-req?  #t)
        (miss     '()))
    (let ((chk! (lambda (nm)
                  (when (and nm (fx< (gpu-prog-resolve-pso! prog 1 nm -1 0 0 0 0) 0))
                    (set! miss (%add-unique nm miss))))))
      (do ((l 0 (fx+ l 1))) ((fx>= l nl))
        (let* ((ly  (vector-ref lays l))
               (sp? (and (split?-fn ly) #t))
               (gt  (:- (gu-t-fn ly) :fixnum))
               (dt  (:- (dn-t-fn ly) :fixnum))
               (ig  (%expected-ind-gu-name sp? gt))
               (id  (%expected-ind-dn-name dt))
               (gg  (%expected-gg-gu-name sp? gt))
               (gd  (%expected-gg-dn-name dt)))
          (if (and ig id) (begin (chk! ig) (chk! id)) (set! ind-req? #f))
          (if (and gg gd) (begin (chk! gg) (chk! gd)) (set! gg-req? #f))))
      (when gg-req? (chk! "mg_moe_coalesce_wave_buckets"))
      (when has-rec?
        (chk! "mg_gdn_conv1d_silu_b")
        (chk! "mg_gdn_conv1d_silu_b_gated")
        (chk! "mg_gdn_recurrence_b1")
        (chk! "mg_gdn_recurrence_b1_gated")
        (chk! "mg_gdn_recurrence_narrow_b_gated")
        (chk! "mg_gdn_recurrence_b_gated")
        (chk! "mg_gdn_recurrence_c16_b_gated")
        (when has-ple?
          (chk! "mg_ple_gate_and_conv_b")
          (chk! "mg_ple_gate_and_conv_b_gated")))
      (values ind-req? gg-req? has-rec? (reverse miss)))))

;; Finalize fail-closed Residency Contract Verification and
;; exact multi-shard Over-RAM Roofline context.
(def (pre-wired-finalize-residency-stratum!
       prog store (stg : pre-wired-transient-staging) stg-up gg-ctx
       (nl : :fixnum) (E : :fixnum) (sbyte : :integer) (dkvmib : :fixnum)
       (lays : :vector)
       (split?-fn : :procedure) (gu-t-fn : :procedure) (dn-t-fn : :procedure)
       (gu-p-fn #f) (gu-o-fn #f) (gu-s-fn #f)
       (dn-p-fn #f) (dn-o-fn #f) (dn-s-fn #f)
       (up-p-fn #f) (up-o-fn #f) (up-s-fn #f))
  => pre-wired-residency-stratum-ctx
  (let* ((pol     WavefrontResidencyStratumPolicy.)
         (sp0?    (and (fx> nl 0) (split?-fn (vector-ref lays 0)) #t))
         (ind-t   (if sp0?
                    (and (pre-wired-split-up-staging? stg-up)
                         (pre-wired-split-up-staging-ind-table (:- stg-up pre-wired-split-up-staging)))
                    (pre-wired-transient-staging-ind-table stg)))
         (ind-ok? (if sp0? (expert-slab-split-ind-table? ind-t) (expert-slab-ind-table? ind-t)))
         (gg-ok?  (pre-wired-grouped-gemm-ctx? gg-ctx))
         (has-r?  (and (gpu-prog-has-recurrent? prog) #t))
         (grec-ok? (or (not has-r?)
                       (and (expert-slab-split-ind-table? ind-t)
                            (expert-slab-split-ind-table-gated-rec-ready?
                              (:- ind-t expert-slab-split-ind-table))))))
    (let-values (((ind-req? gg-req? gated-req? miss)
                  (if (and ind-ok? gg-ok? grec-ok?)
                    (values #t #t has-r? '())
                    (%diagnose-missing-residency-psos prog nl lays split?-fn gu-t-fn dn-t-fn))))
      (let* ((strict?  (and (current-wavefront-strict-residency-contract?)
                            (.@ pol require-residency-contract)
                            #t))
             (verdict  (wavefront-residency-contract-verdict
                         strict? ind-req? ind-ok? gg-req? gg-ok? gated-req? grec-ok? (length miss)))
             (store-b  (gguf-mmap-store-compute-bytes store))
             (ovl-b    (gguf-mmap-store-overlay-bytes store))
             (comp-mib (:- (quotient (+ store-b 1048575) 1048576) :fixnum))
             (ovl-mib  (:- (quotient (+ ovl-b 1048575) 1048576) :fixnum))
             (rt-mib   (:- (quotient (+ (* nl E sbyte) 1048575) 1048576) :fixnum))
             (sp-mib   (fxmax 0 (fx- (fxmax 0 dkvmib) 450)))
             (smib     (fx+ (pre-wired-transient-staging-staging-mib stg)
                            (if (pre-wired-split-up-staging? stg-up)
                              (pre-wired-split-up-staging-staging-mib (:- stg-up pre-wired-split-up-staging))
                              0)))
             (fmib     (wavefront-thermodynamic-stratum-inram-working-set-mib
                         comp-mib rt-mib sp-mib ovl-mib (fx+ 450 smib)))
             (tel      (host-os-detailed-memory-telemetry))
             (ram-mib  (host-memory-telemetry-total-ram-mib tel))
             (gcap-mib (host-memory-telemetry-gpu-working-set-cap-mib tel))
             (eav-mib  (host-memory-telemetry-effective-avail-mib tel))
             (press    (host-memory-telemetry-kernel-pressure-level tel))
             (swp      (host-memory-telemetry-swapout-pages-per-s tel))
             (lumi-bud (resolve-active-lumi-rss-budget-mib ram-mib))
             (lplan    (lumi-bounded-rss-plan
                         ram-mib eav-mib lumi-bud sp-mib 450
                         nl E 8 (:- (quotient (+ sbyte 1023) 1024) :fixnum) press swp))
             (lumi-allow-inram? (lumi-residency-plan-allow-inram? lplan))
             (clean-inram?
                       (and lumi-allow-inram?
                            (wavefront-inram-clean-mmap-admissible?
                              comp-mib ovl-mib 450 (fxmax 0 dkvmib) smib ram-mib gcap-mib eav-mib press swp)))
             (over?    (or (not lumi-allow-inram?)
                           (and (not clean-inram?)
                                (wavefront-thermodynamic-stratum-over-ram-regime?
                                  fmib ram-mib gcap-mib eav-mib (fx+ (fxmax 0 dkvmib) smib) press swp))))
             (sc       (pre-wired-transient-staging-stage-cap stg))
             (pf-cap   (wavefront-over-ram-prefill-cold-cap
                         over? sc 0 E
                         (:- (.@ pol over-ram-prefill-warm-cold-cap) :fixnum)
                         (:- (.@ pol over-ram-prefill-cold-boot-cap) :fixnum)
                         (:- (.@ pol over-ram-prefill-cold-boot-live-pct) :fixnum))))
        (when (and over? (.@ pol over-ram-require-cold-madvise-dontneed))
          (set! (pre-wired-transient-staging-evict-cold-mmap? stg) #t))
        (when (eq? verdict 'rejected-fail-closed)
          (error "pre-wired-expert-slab-driver-finalize!: fail-closed residency contract violation (missing Metal PSOs or stale .kmsl cache)"
                 miss 'ind-ok? ind-ok? 'gg-ok? gg-ok? 'gated-rec-ok? grec-ok?))
        (when (eq? verdict 'degraded-warn)
          (let ((ep (host-console-error-port)))
            (display "[residency-contract] DEGRADED (non-strict): missing=" ep)
            (write miss ep) (newline ep) (force-output ep)))
        (let ((inram (and (not over?)
                          (procedure? gu-p-fn) (procedure? dn-p-fn)
                          (pre-wired-inram-strided-create!
                            prog store stg gg-ctx nl E lays split?-fn
                            gu-p-fn gu-o-fn gu-s-fn dn-p-fn dn-o-fn dn-s-fn
                            stg-up up-p-fn up-o-fn up-s-fn (fxmax 0 dkvmib)))))
          (make-pre-wired-residency-stratum-ctx
            (eq? verdict 'certified) verdict ind-ok? gg-ok? grec-ok? miss
            over? fmib ram-mib pf-cap 0 0 inram))))))

;; Over-RAM Hot-Core-Anchored Mass-Ranked Single-Micro-Wave (`nw = 1`) Prefill Compaction (`OR-2..OR-4`).
;; Strictly:
;;   - Fails closed (`0` pruning) when `not over-ram?` OR `floor-q16 >= 65536` (`zero-ulp-exact`)!
;;   - Keeps spine row `sp-r` `100%` exact and ALL Tier-1 resident experts untouched.
;; Pure Lean-bound Shannon Demand-Only Bulk-Row Deficit Predicate
;; (`OverRamShannonDemandAbsorptionAndMultiBatchPrunerLaw.lean` `OS-1`):
;; A bulk prefill row `b != sp-r` needs cold-expert admission ONLY when its Tier-1
;; resident hot experts fail `hot-cnt >= k-min` or `hot-mass >= (floor-q16/65536) * tot-mass`.
;; Bulk rows already satisfying the `BoundedKl` rate-distortion floor contribute 0 cold demand.
(def (overram-prefill-bulk-row-has-deficit?
       (hot-cnt : :fixnum) (k-min : :fixnum)
       (hot-mass : :flonum) (tot-mass : :flonum) (floor-q16 : :fixnum)) => :boolean
  (let ((fl-f (fl/ (exact->inexact (fxmax 39322 (fxmin 65536 floor-q16))) 65536.0)))
    (or (fx< hot-cnt k-min)
        (fl< hot-mass (fl* fl-f tot-mass)))))

;;   - Ranks cold experts ONLY from Shannon-deficit bulk rows (with `+2.0 * w` Top-1 bonus)
;;     and caps cold union `<= cold-cap <= stage-cap` so `nw = 1` (single micro-wave, 0 stalls).
;;   - Preserves non-empty renormalized rows (never zeros any bulk row!).
;; Returns `(values zw cd rp re ren? pfp)`.
(def (pre-wired-overram-prefill-compact!
       (ctx : pre-wired-residency-stratum-ctx)
       (B : :fixnum) (K : :fixnum) (E : :fixnum)
       (ids-u32 : :u32vector) (ws-f32 : :f32vector)
       (e2s-s32 : :s32vector) (live-hot : :fixnum)
       (stage-cap : :fixnum) (floor-q16 : :fixnum)
       (spine-row : :fixnum) (evict-cold-mmap? : :boolean)
       (shortlist-spine-bounded-kl? : :boolean := #f)
       (t2-e2s-opt #f))
  (let* ((pol       WavefrontResidencyStratumPolicy.)
         (over?     (pre-wired-residency-stratum-ctx-over-ram? ctx))
         (base-ccap (wavefront-over-ram-prefill-batch-cold-cap
                      over? B K stage-cap live-hot E
                      (:- (.@ pol over-ram-prefill-warm-cold-cap) :fixnum)
                      (:- (.@ pol over-ram-prefill-cold-boot-cap) :fixnum)
                      (:- (.@ pol over-ram-prefill-cold-boot-live-pct) :fixnum)))
         (sp-r      (if (and (fx>= spine-row 0) (fx< spine-row B)) spine-row (fx- B 1)))
         (k-min     (bounded-kl-effective-k-min K floor-q16)))
    (if (not (and (wavefront-over-ram-prefill-compact-safe?
                    over? B floor-q16 base-ccap stage-cap #t evict-cold-mmap?)
                  (fx> K 0) (fx> E 0)
                  (fx>= (u32vector-length ids-u32) (fx* B K))
                  (fx>= (f32vector-length ws-f32) (fx* B K))))
      (values 0 0 0 (fxmax 0 B) #f 0)
      (let* ((e2s-len (s32vector-length e2s-s32))
             (t2-v    (and (s32vector? t2-e2s-opt) (:- t2-e2s-opt :s32vector)))
             (t2-len  (if t2-v (s32vector-length t2-v) 0))
             (t2-cap  (fxmax 0 (fx- stage-cap base-ccap)))
             (t2-res  (make-u8vector E 0))
             (t2-used 0)
             (admit   (make-u8vector E 0))
             (zcmass  (make-f32vector E 0.0))
             (cmass   (make-f32vector E 0.0))
             (sp-used 0)
             (zw 0) (cd 0) (rp 0) (re (if shortlist-spine-bounded-kl? 0 1)) (any-ren? #f))
        ;; Pre-mark Tier-2 GPU-resident ring experts (`0` NVMe reads!) within `t2-cap <= stage-cap - base-ccap`
        ;; so `t2-used + cold-admitted <= stage-cap` (`nw == 1`) holds unconditionally.
        (when (and t2-v (fx> t2-cap 0))
          (let ((tot-p (fx* B K)))
            (do ((i 0 (fx+ i 1))) ((or (fx>= i tot-p) (fx>= t2-used t2-cap)))
              (let ((e (u32vector-ref ids-u32 i)))
                (when (and (fx>= e 0) (fx< e E) (fx< e t2-len)
                           (or (fx>= e e2s-len) (fx< (s32vector-ref e2s-s32 e) 0))
                           (fx>= (s32vector-ref t2-v e) 0)
                           (fx= (u8vector-ref t2-res e) 0))
                  (u8vector-set! t2-res e 1)
                  (set! t2-used (fx+ t2-used 1)))))))
        (let ((in-res? (lambda (e)
                         (or (and (fx< e e2s-len) (fx>= (s32vector-ref e2s-s32 e) 0))
                             (not (fx= (u8vector-ref t2-res e) 0))))))
        ;; 1. Spine row `sp-r` admission:
        ;;    - Open-vocab prefill (`shortlist-spine-bounded-kl? = #f`): unconditionally
        ;;      admit ALL non-(Tier-1 ∪ Tier-2) cold experts on `sp-r` (`100%` exact).
        ;;    - Closed-set grammar shortlist (`SMH-4a`, `shortlist-spine-bounded-kl? = #t`):
        ;;      resident-first `BoundedKl` (`k-min`, `floor-q16`) + Top-1 protection
        ;;      (`top1Dropped = 0`), matching `B = 1` / `B = 4` decode exactly!
        (let ((sbase (fx* sp-r K)))
          (if (not shortlist-spine-bounded-kl?)
            (do ((k 0 (fx+ k 1))) ((fx>= k K))
              (let ((e (u32vector-ref ids-u32 (fx+ sbase k)))
                    (w (f32vector-ref ws-f32 (fx+ sbase k))))
                (when (and (fx>= e 0) (fx< e E) (flfinite? w) (fl> w 0.0))
                  (when (and (not (in-res? e))
                             (fx= (u8vector-ref admit e) 0))
                    (u8vector-set! admit e 1)
                    (set! sp-used (fx+ sp-used 1))))))
            (let ((sp-tot 0.0) (sp-ksum 0.0) (sp-kn 0) (t1-e -1) (t1-w -1.0))
              (do ((k 0 (fx+ k 1))) ((fx>= k K))
                (let ((e (u32vector-ref ids-u32 (fx+ sbase k)))
                      (w (f32vector-ref ws-f32 (fx+ sbase k))))
                  (when (and (fx>= e 0) (fx< e E) (flfinite? w) (fl> w 0.0))
                    (set! sp-tot (fl+ sp-tot w))
                    (when (fl> w t1-w) (set! t1-w w) (set! t1-e e))
                    (when (in-res? e)
                      (set! sp-kn (fx+ sp-kn 1))
                      (set! sp-ksum (fl+ sp-ksum w))))))
              ;; Closed-set shortlist cold budget (`shortlistClosedSetColdBudget`): on closed-set shortlist waves
              ;; (`H <= 1.5 bits`), only admit Top-1 cold expert on `sp-r` if `sp-kn == 0`
              ;; (zero-coverage infinite distortion); already-covered spine rows pay 0 SSD I/O!
              (when (and (fx= sp-kn 0)
                         (fx>= t1-e 0)
                         (not (in-res? t1-e))
                         (fx= (u8vector-ref admit t1-e) 0))
                (u8vector-set! admit t1-e 1)
                (set! sp-used (fx+ sp-used 1))
                (set! sp-kn (fx+ sp-kn 1))
                (set! sp-ksum (fl+ sp-ksum t1-w))))))
        (let ((ccap (if shortlist-spine-bounded-kl?
                      (fxmin 1 (fxmax 0 (fx- stage-cap t2-used)))
                      (fxmin base-ccap (fxmax 0 (fx- stage-cap t2-used))))))
        ;; 2. `OS-1` Shannon Demand-Only Cold Mass Accumulation:
        ;;    Skip bulk rows already covered by (Tier-1 ∪ Tier-2) + spine-admitted experts above
        ;;    `floor-q16` & `k-min` (0 wasted cold SSD reads!); accumulate demand ONLY for deficit rows.
        (do ((b 0 (fx+ b 1))) ((fx>= b B))
          (unless (fx= b sp-r)
            (let ((base (fx* b K)) (tot 0.0) (hsum 0.0) (hcnt 0) (t1-e -1) (t1-w -1.0))
              (do ((k 0 (fx+ k 1))) ((fx>= k K))
                (let ((e (u32vector-ref ids-u32 (fx+ base k)))
                      (w (f32vector-ref ws-f32 (fx+ base k))))
                  (when (and (fx>= e 0) (fx< e E) (flfinite? w) (fl> w 0.0))
                    (set! tot (fl+ tot w))
                    (when (fl> w t1-w) (set! t1-w w) (set! t1-e e))
                    (when (or (in-res? e)
                              (not (fx= (u8vector-ref admit e) 0)))
                      (set! hcnt (fx+ hcnt 1))
                      (set! hsum (fl+ hsum w))))))
              (when (and (fl> tot 0.0)
                         (overram-prefill-bulk-row-has-deficit? hcnt k-min hsum tot floor-q16))
                ;; `SMH-3b`: Zero-coverage bulk rows (`hcnt == 0`, infinite distortion!)
                ;; register their Top-1 cold expert into `zcmass` for strict priority admission
                ;; inside `ccap <= stage-cap - t2-used` before partial-coverage deficit rows (`hcnt >= 1`).
                (when (and (fx= hcnt 0) (fx>= t1-e 0)
                           (not (in-res? t1-e))
                           (fx= (u8vector-ref admit t1-e) 0))
                  (f32vector-set! zcmass t1-e (fl+ (f32vector-ref zcmass t1-e) t1-w)))
                (do ((k 0 (fx+ k 1))) ((fx>= k K))
                  (let ((e (u32vector-ref ids-u32 (fx+ base k)))
                        (w (f32vector-ref ws-f32 (fx+ base k))))
                    (when (and (fx>= e 0) (fx< e E) (flfinite? w) (fl> w 0.0)
                               (not (in-res? e))
                               (fx= (u8vector-ref admit e) 0))
                      (f32vector-set! cmass e (fl+ (f32vector-ref cmass e) w)))))
                (when (and (fx>= t1-e 0)
                           (not (in-res? t1-e))
                           (fx= (u8vector-ref admit t1-e) 0))
                  (f32vector-set! cmass t1-e (fl+ (f32vector-ref cmass t1-e) (fl* 2.0 t1-w))))))))
        ;; 2.5. `SMH-3b` Zero-Coverage Infinite-Distortion Priority Admission inside `ccap <= stage-cap - t2-used`.
        (let zlp ()
          (when (fx< sp-used ccap)
            (let ((be -1) (bw 0.0))
              (do ((e 0 (fx+ e 1))) ((fx>= e E))
                (when (fx= (u8vector-ref admit e) 0)
                  (let ((m (f32vector-ref zcmass e)))
                    (when (fl> m bw) (set! bw m) (set! be e)))))
              (when (fx>= be 0)
                (u8vector-set! admit be 1)
                (set! sp-used (fx+ sp-used 1))
                (zlp)))))
        ;; 3. Greedily admit remaining `(ccap - sp-used)` partial-deficit cold experts (`nw = 1` bound!).
        ;;    Closed-set shortlist waves (`shortlist-spine-bounded-kl? = #t`) pay `0`
        ;;    partial-deficit SSD reads (zero-coverage `zlp` already handled above!).
        (unless shortlist-spine-bounded-kl?
          (let ((rem (fxmax 0 (fx- ccap sp-used))))
            (let glp ((picked 0))
              (when (fx< picked rem)
                (let ((be -1) (bw 0.0))
                  (do ((e 0 (fx+ e 1))) ((fx>= e E))
                    (when (fx= (u8vector-ref admit e) 0)
                      (let ((m (f32vector-ref cmass e)))
                        (when (fl> m bw) (set! bw m) (set! be e)))))
                  (when (fx>= be 0)
                    (u8vector-set! admit be 1)
                    (set! sp-used (fx+ sp-used 1))
                    (glp (fx+ picked 1))))))))
        ;; 4. Prune non-admitted cold experts on bulk rows (and `sp-r` under `SMH-4a`
        ;;    shortlist `BoundedKl`) & renormalize kept mass to exact `tot`.
        (do ((b 0 (fx+ b 1))) ((fx>= b B))
          (when (or shortlist-spine-bounded-kl? (not (fx= b sp-r)))
            (let ((base (fx* b K)) (tot 0.0) (ksum 0.0) (vn 0) (kn 0) (t1-k -1) (t1-w -1.0))
              (do ((k 0 (fx+ k 1))) ((fx>= k K))
                (let ((e (u32vector-ref ids-u32 (fx+ base k)))
                      (w (f32vector-ref ws-f32 (fx+ base k))))
                  (if (and (fx>= e 0) (fx< e E) (flfinite? w) (fl> w 0.0))
                    (begin
                      (set! vn (fx+ vn 1)) (set! tot (fl+ tot w))
                      (when (fl> w t1-w) (set! t1-w w) (set! t1-k k))
                      (when (or (in-res? e)
                                (not (fx= (u8vector-ref admit e) 0)))
                        (set! kn (fx+ kn 1)) (set! ksum (fl+ ksum w))))
                    (set! zw (fx+ zw 1)))))
              ;; Never zero a row: if `kn == 0`, protect `t1-k` (admitting if `t2-used + sp-used < stage-cap`).
              (let ((prot-t1? (and (fx= kn 0) (fx>= t1-k 0))))
                (when prot-t1?
                  (let ((e1 (u32vector-ref ids-u32 (fx+ base t1-k))))
                    (when (and (fx< (fx+ t2-used sp-used) stage-cap) (fx>= e1 0) (fx< e1 E) (fx= (u8vector-ref admit e1) 0))
                      (u8vector-set! admit e1 1)
                      (set! sp-used (fx+ sp-used 1)))
                    (set! kn 1) (set! ksum t1-w)))
                (let ((drop (fx- vn kn)))
                  (if (fx<= drop 0)
                    (set! re (fx+ re 1))
                    (let ((sc-f (if (fl> ksum 0.0) (fl/ tot ksum) 1.0)))
                      (set! cd (fx+ cd drop))
                      (set! rp (fx+ rp 1))
                      (set! any-ren? #t)
                      (do ((k 0 (fx+ k 1))) ((fx>= k K))
                        (let ((e (u32vector-ref ids-u32 (fx+ base k)))
                              (w (f32vector-ref ws-f32 (fx+ base k))))
                          (if (and (fx>= e 0) (fx< e E) (flfinite? w) (fl> w 0.0)
                                   (or (and prot-t1? (fx= k t1-k))
                                       (in-res? e)
                                       (not (fx= (u8vector-ref admit e) 0))))
                            (f32vector-set! ws-f32 (fx+ base k)
                              (if (and prot-t1? (fx= k t1-k)) tot (fl* w sc-f)))
                            (begin
                              (u32vector-set! ids-u32 (fx+ base k) E)
                              (f32vector-set! ws-f32 (fx+ base k) 0.0))))))))))))
        (set! (pre-wired-residency-stratum-ctx-prefill-cold-cap ctx) ccap)
        (set! (pre-wired-residency-stratum-ctx-compact-waves ctx)
          (fx+ (pre-wired-residency-stratum-ctx-compact-waves ctx) 1))
        (set! (pre-wired-residency-stratum-ctx-compact-pruned-rows ctx)
          (fx+ (pre-wired-residency-stratum-ctx-compact-pruned-rows ctx) rp))
        (values zw cd rp re any-ren? cd)))))))

(def (pre-wired-residency-stratum-close! ctx prog) => :void
  (when (pre-wired-residency-stratum-ctx? ctx)
    (pre-wired-inram-strided-close!
      (pre-wired-residency-stratum-ctx-inram-strided (:- ctx pre-wired-residency-stratum-ctx))
      prog))
  (void))

(def (pre-wired-residency-stratum-stats ctx) => :list
  (if (not (pre-wired-residency-stratum-ctx? ctx))
    '()
    (let ((c (:- ctx pre-wired-residency-stratum-ctx)))
      (append
        `((fp-certified?       . ,(pre-wired-residency-stratum-ctx-fp-certified? c))
          (fp-verdict          . ,(pre-wired-residency-stratum-ctx-fp-verdict c))
          (fp-ind-ready?       . ,(pre-wired-residency-stratum-ctx-ind-ready? c))
          (fp-gg-ready?        . ,(pre-wired-residency-stratum-ctx-grouped-gemm-ready? c))
          (fp-gated-rec-ready? . ,(pre-wired-residency-stratum-ctx-gated-rec-ready? c))
          (fp-missing-psos     . ,(pre-wired-residency-stratum-ctx-missing-psos c))
          (over-ram?           . ,(pre-wired-residency-stratum-ctx-over-ram? c))
          (model-file-mib      . ,(pre-wired-residency-stratum-ctx-model-file-mib c))
          (host-ram-mib        . ,(pre-wired-residency-stratum-ctx-host-ram-mib c))
          (over-ram-cold-cap   . ,(pre-wired-residency-stratum-ctx-prefill-cold-cap c))
          (over-ram-pf-waves   . ,(pre-wired-residency-stratum-ctx-compact-waves c))
          (over-ram-pf-pruned  . ,(pre-wired-residency-stratum-ctx-compact-pruned-rows c)))
        (pre-wired-inram-strided-stats (pre-wired-residency-stratum-ctx-inram-strided c))))))
