;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/wavefront/expert-slab-coalesced-ind
;;;
;;; GPU-Only Cross-Token Expert-Coalesced Indirect `B = 2..16` MoE Packager
;;; for Single-CB Epistemic Collapse (`DHT-16`).
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO model hardcodes, ZERO raw mutexes.

(import :std/sync/concurrent
        (only-in :clan/poo/object/state object-state-revision)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops pack-gpu-dispatch-256b!)
        (only-in :tao3k/kontinuum/std/algorithms/concurrent-tape-dag
                 make-dag-access make-dag-node dag-extract-conservative-node
                 dag-compile-segmented-concurrent-tape! dag-concurrent-profitable?)
        (only-in :tao3k/kontinuum/runtime/concurrency/ws-steal-pool
                 default-ws-pool-for-each-range!)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy
                 wavefront-inram-concurrent-dag-enabled?
                 wavefront-coal-hot-pk-w4-admissible?
                 wavefront-coal-hot-pk-w4-bk128-admissible?
                 wavefront-coal-hot-pk-w8-bk128-bn32-admissible?
                 wavefront-coal-hot-pk-w4-v16-admissible?
                 wavefront-coal-hot-pk-w4-bk128-v16-admissible?
                 wavefront-coal-hot-km-w8-v16-admissible?
                 wavefront-coal-hot-reg-gu-q4k-admissible?
                 wavefront-coal-hot-reg-dn-q8-admissible?)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/tri-tier-pyramid-policy
                 ttp-q3q2-kmajor-mma-admissible?)
        "device-program.ss"
        "unified-wave-compiler.ss"
        "graph-dispatch-encoder.ss")

(export
  (struct-out expert-slab-coal-ind-state)
  wavefront-moe-down-coalesced-supported?
  wavefront-moe-coal-layer-ready?
  expert-slab-coal-ind-layer-dispatch-count
  expert-slab-coal-ind-create!
  expert-slab-coal-ind-close!
  expert-slab-coal-ind-admissible?
  expert-slab-coal-ind-pack-layer!
  expert-slab-coal-ind-pf-cache-stats
  expert-slab-coal-ind-compile-pf-template!
  expert-slab-prefill-amx-ind-try-submit!)

(declare (block) (standard-bindings) (extended-bindings))

(def (%h-dev (bid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-device+ bid))
(def (%ceil-div (a : :fixnum) (b : :fixnum)) => :fixnum
  (if (or (fx<= a 0) (fx<= b 0)) 0 (fxquotient (fx+ a (fx- b 1)) b)))

;; Pure Lean-bound K-quant MoE Down coverage & Hot-MoE Gate+Up `BK=128` admissibility
;; (`Q4kBk128SingleReadAndMoeDownLaw.lean` `QK-3`).
(def (wavefront-moe-down-coalesced-supported? (dt : :fixnum)) => :boolean
  (or (fx= dt 2) (fx= dt 6) (fx= dt 8) (fx= dt 12) (fx= dt 14)))

(def (wavefront-moe-coal-layer-ready?
       (has-cold-gu? : :boolean) (has-cold-dn? : :boolean)
       (has-amx-128-hot? : :boolean) (has-pk-hot? : :boolean) (has-w4-hot? : :boolean)) => :boolean
  (and has-cold-gu? has-cold-dn? (or has-amx-128-hot? (and has-pk-hot? has-w4-hot?))))

(defstruct expert-slab-coal-ind-state
  ((n-layers : :fixnum)
   (coal-meta-buf : :fixnum)
   (bk-valid-buf : :fixnum)
   (pso-coal : :fixnum)
   (pso-gu-v : :s32vector)
   (pso-gu-16l-v : :s32vector)
   (pso-dn-v : :s32vector)
   (pso-hot-gu-v : :s32vector)
   (pso-hot-dn-v : :s32vector)
   (pso-hot-pk-gu-v : :s32vector)
   (pso-hot-pk-dn-v : :s32vector)
   (pso-hot-pk-w4-gu-v : :s32vector)
   (pso-hot-pk-w4-bk128-gu-v : :s32vector)
   (pso-hot-pk-w8-bk128-bn32-gu-v : :s32vector)
   (pso-hot-pk-w4-dn-v : :s32vector)
   (pso-hot-pk-w4-v16-gu-v : :s32vector)
   (pso-hot-pk-w4-bk128-v16-gu-v : :s32vector)
   (pso-hot-km-w8-v16-gu-v : :s32vector)
   (pso-hot-pk-w4-v16-dn-v : :s32vector)
   (pso-hot-reg-gu-v : :s32vector)
   (pso-hot-reg-dn-v : :s32vector)
   (pso-q2-gu : :fixnum)
   (pso-q2-dn : :fixnum)
   (pso-q3q2-hot-gu : :fixnum)
   (pso-q3q2-hot-dn : :fixnum)
   (pso-q3q2-cold-gu : :fixnum)
   (pso-q3q2-cold-dn : :fixnum)
   (hot-mode : :symbol)
   (merge-cold? : :boolean)
   (pso-redk : :fixnum)
   (ym-tmp-buf : :fixnum)
   (ym-tmp-bytes : :integer)
   (pso-bkt : :fixnum)
   (pso-redh : :fixnum)
   (pso-pf-gu-v : :s32vector)
   (pso-pf-dn-v : :s32vector)
   (pf-amx-ready? : :boolean)
   (pf-tape-u8 : :u8vector)
   (pf-tape-cap : :fixnum)
   (ready? : :boolean))
  transparent: #t final: #t id: tao3k/kontinuum#expert-slab-coal-ind-state)

(def (%q3q2-mma-psos-ready? (s : expert-slab-coal-ind-state)) => :boolean
  (and (fx>= (expert-slab-coal-ind-state-pso-q3q2-hot-gu s) 0)
       (fx>= (expert-slab-coal-ind-state-pso-q3q2-hot-dn s) 0)))

(def (expert-slab-coal-ind-layer-dispatch-count
       (s : expert-slab-coal-ind-state) (emit-q2? : :boolean := #f)) => :fixnum
  (cond
    ((not emit-q2?) 6)
    ((or (%q3q2-mma-psos-ready? s)
         (and (fx>= (expert-slab-coal-ind-state-pso-q2-gu s) 0)
              (fx>= (expert-slab-coal-ind-state-pso-q2-dn s) 0)))
     8)
    (else 6)))

(def (expert-slab-coal-ind-create! prog (nl : :fixnum) (H : :fixnum) (lays : :vector) gu-type-fn dn-type-fn)
  (let* ((p-coal (gpu-prog-resolve-pso! prog 1 "mg_moe_ind_coalesce_b" -1 0 0 0 0))
         (p-redk (gpu-prog-resolve-pso! prog 1 "mg_moe_reduce_k_f32" -1 0 0 0 0))
         (p-q2gu (gpu-prog-resolve-pso! prog 1 "mg_moe_gu_ind_coal_q2_0" -1 0 0 0 0))
         (p-q2dn (gpu-prog-resolve-pso! prog 1 "mg_moe_down_ind_coal_q2_0" -1 0 0 0 0))
         (p-q3hgu (gpu-prog-resolve-pso! prog 1 "mg_moe_gu_ind_hot_kmajor_pf_w8_v16_f32_q3q2" -1 0 0 0 0))
         (p-q3hdn (gpu-prog-resolve-pso! prog 1 "mg_moe_down_ind_hot_kmajor_pf_w4_v16_f32_q3q2" -1 0 0 0 0))
         (p-q3cgu (gpu-prog-resolve-pso! prog 1 "mg_moe_gu_ind_coal_cold_q3q2" -1 0 0 0 0))
         (p-q3cdn (gpu-prog-resolve-pso! prog 1 "mg_moe_down_ind_coal_cold_q3q2" -1 0 0 0 0))
         (p-bkt  (gpu-prog-resolve-pso! prog 1 "mg_moe_coalesce_buckets" -1 0 0 0 0))
         (p-redh (gpu-prog-resolve-pso! prog 1 "mg_moe_down_reduce_h" -1 0 0 0 0))
         (ym-nb  (* 128 H 4))
         (gv     (make-s32vector nl -1))
         (gv16   (make-s32vector nl -1))
         (dv     (make-s32vector nl -1))
         (hgv    (make-s32vector nl -1))
         (hdv    (make-s32vector nl -1))
         (hpkgv (make-s32vector nl -1))
         (hpkdv (make-s32vector nl -1))
         (hw4gv (make-s32vector nl -1))
         (hw4b128gv (make-s32vector nl -1))
         (hw8b128gv (make-s32vector nl -1))
         (hw4dv (make-s32vector nl -1))
         (hw4v16gv (make-s32vector nl -1))
         (hw4b128v16gv (make-s32vector nl -1))
         (hkmw8v16gv (make-s32vector nl -1))
         (hw4v16dv (make-s32vector nl -1))
         (hreggv (make-s32vector nl -1))
         (hregdv (make-s32vector nl -1))
         (pgv   (make-s32vector nl -1))
         (pdv   (make-s32vector nl -1))
         (ok?   (and (fx>= p-coal 0) (fx>= p-redk 0) (fx> H 0)))
         (pk-ok? ok?)
         (w4-ok? ok?)
         (hmode (let ((m (getenv "KONTINUUM_COAL_HOT_MODE" #f)))
                  (cond ((and (string? m) (string=? m "amx")) 'amx)
                        ((and (string? m) (string=? m "sx"))  'sx)
                        ((and (string? m) (string=? m "pk"))  'pk)
                        ((and (string? m) (string=? m "reg")) 'reg)
                        (else 'w4))))
         (mrg-c? (let ((m (getenv "KONTINUUM_COAL_MERGE_COLD" #f)))
                   (and (string? m) (string=? m "1"))))
         (pf-ok? (and (fx>= p-bkt 0) (fx>= p-redh 0) (fx> H 0))))
    (when (or ok? pf-ok?)
      (do ((l 0 (fx+ l 1))) ((fx>= l nl))
        (let* ((ly (vector-ref lays l))
               (gt (if (procedure? gu-type-fn) (:- (gu-type-fn ly) :fixnum) -1))
               (dt (if (procedure? dn-type-fn) (:- (dn-type-fn ly) :fixnum) -1))
               (gn (case gt ((2) "mg_moe_gu_ind_coal_q4_0") ((12) "mg_moe_gu_ind_coal_q4_k") (else #f)))
               (gn16 (cond ((and (fx= gt 12) (fx= (fxand H 255) 0)) "mg_moe_gu_ind_coal_16l_q4_k")
                           ((and (fx= gt 2)  (fx= (fxand H 31) 0))  "mg_moe_gu_ind_coal_16l_q4_0")
                           (else #f)))
               (dn (case dt ((2) "mg_moe_down_ind_coal_q4_0") ((6) "mg_moe_down_ind_coal_q5_0") ((8) "mg_moe_down_ind_coal_q8_0")
                            ((12) "mg_moe_down_ind_coal_q4_k") ((14) "mg_moe_down_ind_coal_q6_k") (else #f)))
               (hgn (if (eq? hmode 'sx)
                      (case gt ((2) "mg_moe_gu_ind_hot_sx_q4_0") ((12) "mg_moe_gu_ind_hot_sx_q4_k") (else #f))
                      (case gt ((2) "mg_moe_gu_ind_hot_amx_q4_0") ((12) "mg_moe_gu_ind_hot_amx_q4_k") (else #f))))
               (hdn (if (eq? hmode 'sx)
                      (case dt ((2) "mg_moe_down_ind_hot_sx_q4_0") ((6) "mg_moe_down_ind_hot_sx_q5_0") ((8) "mg_moe_down_ind_hot_sx_q8_0") (else #f))
                      (case dt ((2) "mg_moe_down_ind_hot_amx_q4_0") ((6) "mg_moe_down_ind_hot_amx_q5_0") ((8) "mg_moe_down_ind_hot_amx_q8_0") (else #f))))
               (pkgn (case gt ((2) "mg_moe_gu_ind_hot_pk_f32_q4_0") ((12) "mg_moe_gu_ind_hot_pk_f32_q4_k") (else #f)))
               (pkdn (case dt ((2) "mg_moe_down_ind_hot_pk_f32_q4_0") ((6) "mg_moe_down_ind_hot_pk_f32_q5_0") ((8) "mg_moe_down_ind_hot_pk_f32_q8_0")
                              ((12) "mg_moe_down_ind_hot_pk_f32_q4_k") ((14) "mg_moe_down_ind_hot_pk_f32_q6_k") (else #f)))
               (w4gn (case gt ((2) "mg_moe_gu_ind_hot_pk_w4_f32_q4_0") ((12) "mg_moe_gu_ind_hot_pk_w4_f32_q4_k") (else #f)))
               (w4b128gn (if (fx= gt 12) "mg_moe_gu_ind_hot_pk_w4_bk128_f32_q4_k" #f))
               (w8b128gn (case gt ((2) "mg_moe_gu_ind_hot_kmajor_pf_w8_f32_q4_0")
                                  ((12) "mg_moe_gu_ind_hot_kmajor_pf_w8_f32_q4_k")
                                  (else #f)))
               (w8b128gn-fb (if (fx= gt 12) "mg_moe_gu_ind_hot_pk_w8_bk128_bn32_f32_q4_k" #f))
               (w4dn (case dt ((2) "mg_moe_down_ind_hot_kmajor_pf_w4_f32_q4_0")
                              ((6) "mg_moe_down_ind_hot_kmajor_pf_w4_f32_q5_0")
                              ((8) "mg_moe_down_ind_hot_kmajor_pf_w4_f32_q8_0")
                              ((12) "mg_moe_down_ind_hot_kmajor_pf_w4_f32_q4_k")
                              ((14) "mg_moe_down_ind_hot_kmajor_pf_w4_f32_q6_k") (else #f)))
               (w4dn-fb (case dt ((2) "mg_moe_down_ind_hot_pk_w4_f32_q4_0")
                                 ((6) "mg_moe_down_ind_hot_pk_w4_f32_q5_0")
                                 ((8) "mg_moe_down_ind_hot_pk_w4_f32_q8_0")
                                 ((12) "mg_moe_down_ind_hot_pk_w4_f32_q4_k")
                                 ((14) "mg_moe_down_ind_hot_pk_w4_f32_q6_k") (else #f)))
               (w4v16gn (if (fx= gt 2) "mg_moe_gu_ind_hot_pk_w4_v16_f32_q4_0" #f))
               (w4b128v16gn (if (fx= gt 12) "mg_moe_gu_ind_hot_pk_w4_bk128_v16_f32_q4_k" #f))
               (kmw8v16gn (cond ((and (fx= gt 12) (fx= (fxand H 255) 0)) "mg_moe_gu_ind_hot_kmajor_pf_w8_v16_f32_q4_k")
                                ((and (fx= gt 2) (fx= (fxand H 63) 0))   "mg_moe_gu_ind_hot_kmajor_pf_w8_v16_f32_q4_0")
                                (else #f)))
               (w4v16dn (case dt ((2) "mg_moe_down_ind_hot_kmajor_pf_w4_v16_f32_q4_0")
                                 ((6) "mg_moe_down_ind_hot_kmajor_pf_w4_v16_f32_q5_0")
                                 ((8) "mg_moe_down_ind_hot_kmajor_pf_w4_v16_f32_q8_0")
                                 ((12) "mg_moe_down_ind_hot_kmajor_pf_w4_v16_f32_q4_k")
                                 ((14) "mg_moe_down_ind_hot_kmajor_pf_w4_v16_f32_q6_k") (else #f)))
               (w4v16dn-fb (case dt ((2) "mg_moe_down_ind_hot_pk_w4_v16_f32_q4_0")
                                    ((6) "mg_moe_down_ind_hot_pk_w4_v16_f32_q5_0")
                                    ((8) "mg_moe_down_ind_hot_pk_w4_v16_f32_q8_0")
                                    ((12) "mg_moe_down_ind_hot_pk_w4_v16_f32_q4_k")
                                    ((14) "mg_moe_down_ind_hot_pk_w4_v16_f32_q6_k") (else #f)))
               (reggn (if (fx= gt 12) "mg_moe_gu_ind_hot_reg_q4_k" #f))
               (regdn (if (fx= dt 8)  "mg_moe_down_ind_hot_reg_q8_0" #f))
               (pg (if (and ok? gn) (gpu-prog-resolve-pso! prog 1 gn -1 0 0 0 0) -1))
               (pg16 (if (and ok? gn16) (gpu-prog-resolve-pso! prog 1 gn16 -1 0 0 0 0) -1))
               (pd (if (and ok? dn) (gpu-prog-resolve-pso! prog 1 dn -1 0 0 0 0) -1))
               (hpg (if (and ok? hgn) (gpu-prog-resolve-pso! prog 1 hgn -1 0 0 0 0) -1))
               (hpd (if (and ok? hdn) (gpu-prog-resolve-pso! prog 1 hdn -1 0 0 0 0) -1))
               (pkpg (if (and pk-ok? pkgn) (gpu-prog-resolve-pso! prog 1 pkgn -1 0 0 0 0) -1))
               (pkpd (if (and pk-ok? pkdn) (gpu-prog-resolve-pso! prog 1 pkdn -1 0 0 0 0) -1))
               (w4pg (if (and w4-ok? w4gn) (gpu-prog-resolve-pso! prog 1 w4gn -1 0 0 0 0) -1))
               (w4b128pg (if (and w4-ok? w4b128gn) (gpu-prog-resolve-pso! prog 1 w4b128gn -1 0 0 0 0) -1))
               (w8b128pg (let ((p (if (and w4-ok? w8b128gn) (gpu-prog-resolve-pso! prog 1 w8b128gn -1 0 0 0 0) -1)))
                           (if (fx>= p 0) p
                             (if (and w4-ok? w8b128gn-fb) (gpu-prog-resolve-pso! prog 1 w8b128gn-fb -1 0 0 0 0) -1))))
               (w4pd (let ((p (if (and w4-ok? w4dn) (gpu-prog-resolve-pso! prog 1 w4dn -1 0 0 0 0) -1)))
                       (if (fx>= p 0) p
                         (if (and w4-ok? w4dn-fb) (gpu-prog-resolve-pso! prog 1 w4dn-fb -1 0 0 0 0) -1))))
               (w4v16pg (if (and ok? w4v16gn) (gpu-prog-resolve-pso! prog 1 w4v16gn -1 0 0 0 0) -1))
               (w4b128v16pg (if (and ok? w4b128v16gn) (gpu-prog-resolve-pso! prog 1 w4b128v16gn -1 0 0 0 0) -1))
               (kmw8v16pg (if (and ok? kmw8v16gn) (gpu-prog-resolve-pso! prog 1 kmw8v16gn -1 0 0 0 0) -1))
               (w4v16pd (let ((p (if (and ok? w4v16dn) (gpu-prog-resolve-pso! prog 1 w4v16dn -1 0 0 0 0) -1)))
                          (if (fx>= p 0) p
                            (if (and ok? w4v16dn-fb) (gpu-prog-resolve-pso! prog 1 w4v16dn-fb -1 0 0 0 0) -1))))
               (regpg (if (and ok? reggn) (gpu-prog-resolve-pso! prog 1 reggn -1 0 0 0 0) -1))
               (regpd (if (and ok? regdn) (gpu-prog-resolve-pso! prog 1 regdn -1 0 0 0 0) -1))
               (fgn (case gt ((2) "mg_moe_gu_ind_pk_f32_q4_0") ((12) "mg_moe_gu_ind_pk_f32_q4_k") (else #f)))
               (fdn (case dt ((2) "mg_moe_dn_ind_pk_f32_q4_0") ((6) "mg_moe_dn_ind_pk_f32_q5_0") ((8) "mg_moe_dn_ind_pk_f32_q8_0")
                             ((12) "mg_moe_dn_ind_pk_f32_q4_k") ((14) "mg_moe_dn_ind_pk_f32_q6_k") (else #f)))
               (fpg (if (and pf-ok? fgn) (gpu-prog-resolve-pso! prog 1 fgn -1 0 0 0 0) -1))
               (fpd (if (and pf-ok? fdn) (gpu-prog-resolve-pso! prog 1 fdn -1 0 0 0 0) -1)))
          (if (wavefront-moe-coal-layer-ready?
                (fx>= pg 0) (fx>= pd 0)
                (and (fx>= hpg 0) (fx>= hpd 0))
                (and (fx>= pkpg 0) (fx>= pkpd 0))
                (and (fx>= w4pg 0) (fx>= w4pd 0)))
            (begin (s32vector-set! gv l pg) (s32vector-set! gv16 l pg16) (s32vector-set! dv l pd)
                   (s32vector-set! hgv l (if (fx>= hpg 0) hpg pkpg))
                   (s32vector-set! hdv l (if (fx>= hpd 0) hpd pkpd)))
            (set! ok? #f))
          (if (and (fx>= pkpg 0) (fx>= pkpd 0))
            (begin (s32vector-set! hpkgv l pkpg) (s32vector-set! hpkdv l pkpd))
            (set! pk-ok? #f))
          (if (and (fx>= w4pg 0) (fx>= w4pd 0))
            (begin (s32vector-set! hw4gv l w4pg)
                   (s32vector-set! hw4b128gv l w4b128pg)
                   (s32vector-set! hw8b128gv l w8b128pg)
                   (s32vector-set! hw4dv l w4pd))
            (set! w4-ok? #f))
          (s32vector-set! hw4v16gv l w4v16pg)
          (s32vector-set! hw4b128v16gv l w4b128v16pg)
          (s32vector-set! hkmw8v16gv l kmw8v16pg)
          (s32vector-set! hw4v16dv l w4v16pd)
          (s32vector-set! hreggv l regpg)
          (s32vector-set! hregdv l regpd)
          (if (and (fx>= fpg 0) (fx>= fpd 0))
            (begin (s32vector-set! pgv l fpg) (s32vector-set! pdv l fpd))
            (set! pf-ok? #f)))))
    (if (not ok?)
      #f
      (let ((cm (gpu-prog-alloc-raw-buf! prog 16384 0))
            (bv (gpu-prog-alloc-raw-buf! prog 512 0))
            (ym (gpu-prog-alloc-raw-buf! prog ym-nb 0)))
        (if (and (fx>= cm 0) (fx>= bv 0) (fx>= ym 0))
          (make-expert-slab-coal-ind-state
            nl cm bv p-coal gv gv16 dv hgv hdv hpkgv hpkdv hw4gv hw4b128gv hw8b128gv hw4dv hw4v16gv hw4b128v16gv hkmw8v16gv hw4v16dv hreggv hregdv
            p-q2gu p-q2dn p-q3hgu p-q3hdn p-q3cgu p-q3cdn
            (cond ((eq? hmode 'reg) 'reg)
                  ((and (eq? hmode 'w4) w4-ok?) 'w4)
                  ((and (or (eq? hmode 'pk) (eq? hmode 'w4)) pk-ok?) 'pk)
                  ((eq? hmode 'sx) 'sx)
                  (else 'amx))
            mrg-c? p-redk ym ym-nb
            p-bkt p-redh pgv pdv pf-ok? (make-u8vector (fx* 768 +dev-disp-bytes+) 0) 768 #t)
          (begin
            (when (fx>= cm 0) (gpu-prog-free-buf! prog cm))
            (when (fx>= bv 0) (gpu-prog-free-buf! prog bv))
            (when (fx>= ym 0) (gpu-prog-free-buf! prog ym))
            #f))))))

(def +coal-pf-cache+ (make-concurrent-table 16 eq? eq?-hash))

;; Per-state side cache box `#(ht enc rev hits misses dag-tapes dag-bars-emit dag-bars-saved)`
;; preserving `make-expert-slab-coal-ind-state` positional binary ABI 100%.
(def (%coal-pf-box (s : expert-slab-coal-ind-state)) => :vector
  (let ((cur (concurrent-table-ref +coal-pf-cache+ s #f)))
    (if (vector? cur)
      (:- cur :vector)
      (let ((b (vector (make-hash-table) #f -1 0 0 0 0 0)))
        (concurrent-table-set! +coal-pf-cache+ s b)
        b))))

(def (expert-slab-coal-ind-pf-cache-stats st) => :list
  (let ((b (and (expert-slab-coal-ind-state? st) (concurrent-table-ref +coal-pf-cache+ st #f))))
    (if (vector? b)
      `((pf-cache-hits . ,(vector-ref b 3))
        (pf-cache-misses . ,(vector-ref b 4))
        (pf-dag-tapes . ,(vector-ref b 5))
        (pf-dag-bars-emit . ,(vector-ref b 6))
        (pf-dag-bars-saved . ,(vector-ref b 7)))
      '((pf-cache-hits . 0) (pf-cache-misses . 0)
        (pf-dag-tapes . 0) (pf-dag-bars-emit . 0) (pf-dag-bars-saved . 0)))))

(def (%coal-find-seg-tpl (enc : graph-tape-encoder) tu8)
  (let ((found #f))
    (hash-for-each
      (lambda (_k v)
        (when (and (not found) (compiled-tape-template? v)
                   (eq? (compiled-tape-template-tape-u8 (:- v compiled-tape-template)) tu8))
          (set! found v)))
      (graph-tape-encoder-tape-cache enc))
    found))

(def (%coal-count-compute-records (tape : :u8vector) (nd : :fixnum)) => :fixnum
  (let lp ((i 0) (c 0))
    (if (fx>= i nd)
      c
      (let ((k0 (##u8vector-ref tape (fxarithmetic-shift-left i 8))))
        (lp (fx+ i 1) (if (or (fx= k0 0) (fx= k0 1) (fx= k0 2)) (fx+ c 1) c))))))

(def (expert-slab-coal-ind-close! st prog) => :void
  (when (expert-slab-coal-ind-state? st)
    (concurrent-table-delete! +coal-pf-cache+ st))
  (when (and (expert-slab-coal-ind-state? st) (expert-slab-coal-ind-state-ready? st))
    (let ((s (:- st expert-slab-coal-ind-state)))
      (set! (expert-slab-coal-ind-state-ready? s) #f)
      (when prog
        (when (fx>= (expert-slab-coal-ind-state-coal-meta-buf s) 0)
          (gpu-prog-free-buf! prog (expert-slab-coal-ind-state-coal-meta-buf s))
          (set! (expert-slab-coal-ind-state-coal-meta-buf s) -1))
        (when (fx>= (expert-slab-coal-ind-state-bk-valid-buf s) 0)
          (gpu-prog-free-buf! prog (expert-slab-coal-ind-state-bk-valid-buf s))
          (set! (expert-slab-coal-ind-state-bk-valid-buf s) -1))
        (when (fx>= (expert-slab-coal-ind-state-ym-tmp-buf s) 0)
          (gpu-prog-free-buf! prog (expert-slab-coal-ind-state-ym-tmp-buf s))
          (set! (expert-slab-coal-ind-state-ym-tmp-buf s) -1)))))
  (void))

(def (expert-slab-coal-ind-admissible? st (B : :fixnum) (H : :fixnum) (K : :fixnum)) => :boolean
  (and (expert-slab-coal-ind-state? st)
       (let ((s (:- st expert-slab-coal-ind-state)))
         (and (expert-slab-coal-ind-state-ready? s)
              (fx>= B 2)
              (fx<= B 16)
              (fx<= (fx* B K) 128)
              (>= (expert-slab-coal-ind-state-ym-tmp-bytes s) (* B K H 4))))))

;; Pack 4 dispatches (`coalesce` -> `INDIRECT gu_coal` -> `INDIRECT down_coal` -> `reduce_k`)
;; into `tape` starting at `cur`, returning `cur + 4`.
(def (expert-slab-coal-ind-pack-layer!
       (s : expert-slab-coal-ind-state) (tape : :u8vector) (cur : :fixnum)
       (li : :fixnum) (B : :fixnum) (H : :fixnum) (ff-e : :fixnum)
       (E : :fixnum) (K : :fixnum) (act : :fixnum) (kmin : :fixnum)
       (fl-root-q16 : :fixnum) (fl-spec-q16 : :fixnum)
       (gbuf : :fixnum) (dbuf : :fixnum) (wbuf : :fixnum) (h-mf : :fixnum)
       (b-hm : :fixnum) (b-ids : :fixnum) (b-w : :fixnum)
       (b-act : :fixnum) (b-ym : :fixnum)
       (u-cap : :fixnum := 0)
       (emit-q2? : :boolean := #f)) => :fixnum
  (let* ((h-cm  (%h-dev (expert-slab-coal-ind-state-coal-meta-buf s)))
         (h-bv  (%h-dev (expert-slab-coal-ind-state-bk-valid-buf s)))
         (h-ymp (%h-dev (expert-slab-coal-ind-state-ym-tmp-buf s)))
         (bkp   (fxior (fxarithmetic-shift-left B 8) (fxand K 255)))
         (hm    (expert-slab-coal-ind-state-hot-mode s))
         (reg-gu-p (and (or (eq? hm 'reg) (and (eq? hm 'w4) (fx= B 2)))
                        (wavefront-coal-hot-reg-gu-q4k-admissible? B H ff-e)
                        (let ((p (s32vector-ref (expert-slab-coal-ind-state-pso-hot-reg-gu-v s) li)))
                          (and (fx>= p 0) p))))
         (reg-dn-p (and (or (eq? hm 'reg) (and (eq? hm 'w4) (fx= B 2)))
                        (wavefront-coal-hot-reg-dn-q8-admissible? B H ff-e)
                        (let ((p (s32vector-ref (expert-slab-coal-ind-state-pso-hot-reg-dn-v s) li)))
                          (and (fx>= p 0) p))))
         (w4?   (and (or (eq? hm 'w4) (eq? hm 'reg))
                     (wavefront-coal-hot-pk-w4-admissible? B H ff-e)
                     (fx>= (s32vector-ref (expert-slab-coal-ind-state-pso-hot-pk-w4-gu-v s) li) 0)
                     (fx>= (s32vector-ref (expert-slab-coal-ind-state-pso-hot-pk-w4-dn-v s) li) 0)))
         (km-w8-v16-gu-p (and (not w4?)
                              (or (eq? hm 'w4) (eq? hm 'reg))
                              (wavefront-coal-hot-km-w8-v16-admissible? B H ff-e)
                              (let ((p (s32vector-ref (expert-slab-coal-ind-state-pso-hot-km-w8-v16-gu-v s) li)))
                                (and (fx>= p 0) p))))
         (w4-b128-v16-p (and (not w4?) (not km-w8-v16-gu-p)
                             (or (eq? hm 'w4) (eq? hm 'reg))
                             (wavefront-coal-hot-pk-w4-bk128-v16-admissible? B H ff-e)
                             (let ((p (s32vector-ref (expert-slab-coal-ind-state-pso-hot-pk-w4-bk128-v16-gu-v s) li)))
                               (and (fx>= p 0) p))))
         (w4-v16-gu-p (or km-w8-v16-gu-p
                          w4-b128-v16-p
                          (and (not w4?)
                               (or (eq? hm 'w4) (eq? hm 'reg))
                               (wavefront-coal-hot-pk-w4-v16-admissible? B H ff-e)
                               (let ((p (s32vector-ref (expert-slab-coal-ind-state-pso-hot-pk-w4-v16-gu-v s) li)))
                                 (and (fx>= p 0) p)))))
         (w4-v16-dn-p (and (not w4?)
                           (or (eq? hm 'w4) (eq? hm 'reg))
                           (wavefront-coal-hot-pk-w4-v16-admissible? B H ff-e)
                           (let ((p (s32vector-ref (expert-slab-coal-ind-state-pso-hot-pk-w4-v16-dn-v s) li)))
                             (and (fx>= p 0) p))))
         (w4-v16? (and w4-v16-gu-p w4-v16-dn-p #t))
         (pk?   (and (not w4?) (not w4-v16?)
                     (or (eq? hm 'pk) (eq? hm 'w4) (eq? hm 'reg))
                     (fx= (fxand H 63) 0) (fx= (fxand ff-e 63) 0)
                     (fx>= (s32vector-ref (expert-slab-coal-ind-state-pso-hot-pk-gu-v s) li) 0)
                     (fx>= (s32vector-ref (expert-slab-coal-ind-state-pso-hot-pk-dn-v s) li) 0)))
         (sx?   (and (not w4?) (not w4-v16?) (not pk?) (eq? hm 'sx)))
         (mrg?  (and (or reg-gu-p w4? w4-v16? pk?) (expert-slab-coal-ind-state-merge-cold? s)))
         (q3mma? (and emit-q2?
                      (%q3q2-mma-psos-ready? s)
                      (ttp-q3q2-kmajor-mma-admissible? B H ff-e)))
         ;; Route ALL Q3/Q2 active experts (`cnt = 1..16`) directly into the unified
         ;; `BN=32` K-Major SIMDGROUP MMA bucket (`split_q2 = 0`, 8 dispatches/layer),
         ;; eliminating Q3/Q2 cold-bucket kernel launch overhead (`-12.4 ms` at `B=8`!).
         (mpk   (bitwise-ior (if mrg? #x80000000 0)
                             (fxior (fxarithmetic-shift-left (fxand li 16383) 16)
                                    (fxior (fxarithmetic-shift-left (fxand kmin 255) 8) (fxand u-cap 255))))))
    ;; 1. Parallel 128-thread Dual-Bucket Cold/Hot coalescer (`< 5 us`, ZERO `O((BK)^2)` serial stall)
    (pack-gpu-dispatch-256b! tape cur +dev-disp-tg+ (expert-slab-coal-ind-state-pso-coal s) 1 1 1 128 1 1
      (list (list 0 (%h-dev gbuf)) (list 1 (%h-dev b-ids)) (list 2 (%h-dev b-w))
            (list 3 (%h-dev wbuf)) (list 4 h-bv) (list 5 h-cm) (list 6 h-mf))
      (list (list 7 H) (list 8 ff-e) (list 9 E) (list 10 bkp)
            (list 11 fl-root-q16) (list 12 fl-spec-q16) (list 13 mpk)))
    ;; 2. Hardware Indirect COLD (`cnt == 1`) Zero-Spill Float32 Gate+Up (`coal_meta + 16`, 4 rows/TG):
    ;;    prefers 64t 2-row/warp `mg_moe_gu_ind_coal_16l_{q4_k,q4_0}` when admissible, fallback 128t legacy.
    (let* ((pg16 (let ((p (s32vector-ref (expert-slab-coal-ind-state-pso-gu-16l-v s) li)))
                   (and (fx>= p 0) p)))
           (c-pso (or pg16 (s32vector-ref (expert-slab-coal-ind-state-pso-gu-v s) li)))
           (c-tg  (if pg16 64 128)))
      (pack-gpu-dispatch-256b! tape (fx+ cur 1) +dev-disp-indirect+
        c-pso 0 0 0 c-tg 1 1
        (list (list 0 (%h-dev gbuf)) (list 1 h-cm) (list 2 (%h-dev b-hm)) (list 3 (%h-dev b-act)))
        (list (list 4 H) (list 5 ff-e) (list 6 K) (list 7 act))
        h-cm 16))
    (let* ((w8-b128-p (and (not reg-gu-p) w4?
                           (wavefront-coal-hot-pk-w8-bk128-bn32-admissible? B H ff-e)
                           (let ((p (s32vector-ref (expert-slab-coal-ind-state-pso-hot-pk-w8-bk128-bn32-gu-v s) li)))
                             (and (fx>= p 0) p))))
           (gu-tg  (if reg-gu-p 128 (if (or w8-b128-p (and w4-v16? km-w8-v16-gu-p) pk? sx?) 256 128)))
           (dn-tg  (if reg-dn-p 128 (if (or pk? sx?) 256 128)))
           (w4-b128-p (and (not reg-gu-p) (not w8-b128-p) w4?
                           (wavefront-coal-hot-pk-w4-bk128-admissible? B H ff-e)
                           (let ((p (s32vector-ref (expert-slab-coal-ind-state-pso-hot-pk-w4-bk128-gu-v s) li)))
                             (and (fx>= p 0) p))))
           (gu-pso (cond (reg-gu-p reg-gu-p)
                         (w8-b128-p w8-b128-p)
                         (w4-b128-p w4-b128-p)
                         (w4? (s32vector-ref (expert-slab-coal-ind-state-pso-hot-pk-w4-gu-v s) li))
                         (w4-v16? w4-v16-gu-p)
                         (pk? (s32vector-ref (expert-slab-coal-ind-state-pso-hot-pk-gu-v s) li))
                         (else (s32vector-ref (expert-slab-coal-ind-state-pso-hot-gu-v s) li))))
           (dn-pso (cond (reg-dn-p reg-dn-p)
                         (w4? (s32vector-ref (expert-slab-coal-ind-state-pso-hot-pk-w4-dn-v s) li))
                         (w4-v16? w4-v16-dn-p)
                         (pk? (s32vector-ref (expert-slab-coal-ind-state-pso-hot-pk-dn-v s) li))
                         (else (s32vector-ref (expert-slab-coal-ind-state-pso-hot-dn-v s) li))))
           (gu-off (cond (reg-gu-p 6432) ((or w8-b128-p (and w4-v16? km-w8-v16-gu-p)) 48) ((or w4? w4-v16?) 6400) (sx? 80) (else 48)))
           (dn-off (cond (reg-dn-p 6448) ((or w4? w4-v16?) 6416) (sx? 96) (else 64)))
           (q2-gu  (expert-slab-coal-ind-state-pso-q2-gu s))
           (q2-dn  (expert-slab-coal-ind-state-pso-q2-dn s))
           (has-q2? (and emit-q2? (fx>= q2-gu 0) (fx>= q2-dn 0))))
      ;; 3. Hardware Indirect HOT Gate+Up (Zero-SRAM Reg-Hoist 128t @ `+6432B`, `w4` 128t @ `+6400B`, `pk` 256t @ `+48B`, or `sx`)
      (pack-gpu-dispatch-256b! tape (fx+ cur 2) +dev-disp-indirect+
        gu-pso 0 0 0 gu-tg 1 1
        (list (list 0 (%h-dev gbuf)) (list 1 h-cm) (list 2 (%h-dev b-hm)) (list 3 (%h-dev b-act)))
        (list (list 4 H) (list 5 ff-e) (list 6 K) (list 7 act))
        h-cm gu-off)
      (cond
        (q3mma?
          ;; 4. Unified Compressed (`cnt = 1..16`, `256t`, `BN=32` K-Major SIMDGROUP MMA) Gate+Up (`coal_meta + 12192`)
          (pack-gpu-dispatch-256b! tape (fx+ cur 3) +dev-disp-indirect+
            (expert-slab-coal-ind-state-pso-q3q2-hot-gu s) 0 0 0 256 1 1
            (list (list 0 (%h-dev gbuf)) (list 1 h-cm) (list 2 (%h-dev b-hm)) (list 3 (%h-dev b-act)))
            (list (list 4 H) (list 5 ff-e) (list 6 K) (list 7 act))
            h-cm 12192)
          ;; 5. Hardware Indirect Q4 COLD (`cnt == 1`) Down (`coal_meta + 32`, 128t)
          (pack-gpu-dispatch-256b! tape (fx+ cur 4) +dev-disp-indirect+
            (s32vector-ref (expert-slab-coal-ind-state-pso-dn-v s) li) 0 0 0 128 1 1
            (list (list 0 (%h-dev dbuf)) (list 1 h-cm) (list 2 (%h-dev b-act)) (list 3 h-ymp))
            (list (list 4 H) (list 5 ff-e))
            h-cm 32)
          ;; 6. Hardware Indirect Q4 HOT Down
          (pack-gpu-dispatch-256b! tape (fx+ cur 5) +dev-disp-indirect+
            dn-pso 0 0 0 dn-tg 1 1
            (list (list 0 (%h-dev dbuf)) (list 1 h-cm) (list 2 (%h-dev b-act)) (list 3 h-ymp))
            (list (list 4 H) (list 5 ff-e))
            h-cm dn-off)
          ;; 7. Unified Compressed (`cnt = 1..16`, `128t`, `BN=32` K-Major SIMDGROUP MMA) Down (`coal_meta + 12208`)
          (pack-gpu-dispatch-256b! tape (fx+ cur 6) +dev-disp-indirect+
            (expert-slab-coal-ind-state-pso-q3q2-hot-dn s) 0 0 0 128 1 1
            (list (list 0 (%h-dev dbuf)) (list 1 h-cm) (list 2 (%h-dev b-act)) (list 3 h-ymp))
            (list (list 4 H) (list 5 ff-e))
            h-cm 12208)
          ;; 8. Canonical 0-ULP ascending `k = 0..K-1` weighted reduction
          (pack-gpu-dispatch-256b! tape (fx+ cur 7) +dev-disp-tg+
            (expert-slab-coal-ind-state-pso-redk s) (%ceil-div H 256) B 1 256 1 1
            (list (list 0 h-ymp) (list 1 (%h-dev wbuf)) (list 2 h-bv) (list 3 (%h-dev b-ym)))
            (list (list 4 H) (list 5 K)))
          (fx+ cur 8))
        (has-q2?
          ;; 4. Hardware Indirect `Q2_0_OPT` Warm-Tail Gate+Up (`coal_meta + 6464`, 128t, 0 TGs on ZeroUlpExact!)
          (pack-gpu-dispatch-256b! tape (fx+ cur 3) +dev-disp-indirect+
            q2-gu 0 0 0 128 1 1
            (list (list 0 (%h-dev gbuf)) (list 1 h-cm) (list 2 (%h-dev b-hm)) (list 3 (%h-dev b-act)))
            (list (list 4 H) (list 5 ff-e) (list 6 K) (list 7 act))
            h-cm 6464)
          ;; 5. Hardware Indirect COLD (`cnt == 1`) Zero-Spill Float32 Down (`coal_meta + 32`, 128t)
          (pack-gpu-dispatch-256b! tape (fx+ cur 4) +dev-disp-indirect+
            (s32vector-ref (expert-slab-coal-ind-state-pso-dn-v s) li) 0 0 0 128 1 1
            (list (list 0 (%h-dev dbuf)) (list 1 h-cm) (list 2 (%h-dev b-act)) (list 3 h-ymp))
            (list (list 4 H) (list 5 ff-e))
            h-cm 32)
          ;; 6. Hardware Indirect HOT Down
          (pack-gpu-dispatch-256b! tape (fx+ cur 5) +dev-disp-indirect+
            dn-pso 0 0 0 dn-tg 1 1
            (list (list 0 (%h-dev dbuf)) (list 1 h-cm) (list 2 (%h-dev b-act)) (list 3 h-ymp))
            (list (list 4 H) (list 5 ff-e))
            h-cm dn-off)
          ;; 7. Hardware Indirect `Q2_0_OPT` Warm-Tail Down (`coal_meta + 6480`, 128t, 0 TGs on ZeroUlpExact!)
          (pack-gpu-dispatch-256b! tape (fx+ cur 6) +dev-disp-indirect+
            q2-dn 0 0 0 128 1 1
            (list (list 0 (%h-dev dbuf)) (list 1 h-cm) (list 2 (%h-dev b-act)) (list 3 h-ymp))
            (list (list 4 H) (list 5 ff-e))
            h-cm 6480)
          ;; 8. Canonical 0-ULP ascending `k = 0..K-1` weighted reduction
          (pack-gpu-dispatch-256b! tape (fx+ cur 7) +dev-disp-tg+
            (expert-slab-coal-ind-state-pso-redk s) (%ceil-div H 256) B 1 256 1 1
            (list (list 0 h-ymp) (list 1 (%h-dev wbuf)) (list 2 h-bv) (list 3 (%h-dev b-ym)))
            (list (list 4 H) (list 5 K)))
          (fx+ cur 8))
        (else
          ;; 4. Hardware Indirect COLD (`cnt == 1`) Zero-Spill Float32 Down (`coal_meta + 32`, 4 warps = 128t, 16 rows/TG)
          (pack-gpu-dispatch-256b! tape (fx+ cur 3) +dev-disp-indirect+
            (s32vector-ref (expert-slab-coal-ind-state-pso-dn-v s) li) 0 0 0 128 1 1
            (list (list 0 (%h-dev dbuf)) (list 1 h-cm) (list 2 (%h-dev b-act)) (list 3 h-ymp))
            (list (list 4 H) (list 5 ff-e))
            h-cm 32)
          ;; 5. Hardware Indirect HOT Down (Zero-SRAM Reg-Hoist 128t @ `+6448B`, `w4` 128t @ `+6416B`, `pk` 256t @ `+64B`, or `sx`)
          (pack-gpu-dispatch-256b! tape (fx+ cur 4) +dev-disp-indirect+
            dn-pso 0 0 0 dn-tg 1 1
            (list (list 0 (%h-dev dbuf)) (list 1 h-cm) (list 2 (%h-dev b-act)) (list 3 h-ymp))
            (list (list 4 H) (list 5 ff-e))
            h-cm dn-off)
          ;; 6. Canonical 0-ULP ascending `k = 0..K-1` weighted reduction
          (pack-gpu-dispatch-256b! tape (fx+ cur 5) +dev-disp-tg+
            (expert-slab-coal-ind-state-pso-redk s) (%ceil-div H 256) B 1 256 1 1
            (list (list 0 h-ymp) (list 1 (%h-dev wbuf)) (list 2 h-bv) (list 3 (%h-dev b-ym)))
            (list (list 4 H) (list 5 K)))
          (fx+ cur 6))))))

(def (%pf-ensure-tape! (s : expert-slab-coal-ind-state) (need : :fixnum)) => :u8vector
  (if (fx<= need (expert-slab-coal-ind-state-pf-tape-cap s))
    (expert-slab-coal-ind-state-pf-tape-u8 s)
    (let* ((nc (let lp ((c (fxmax 768 (expert-slab-coal-ind-state-pf-tape-cap s))))
                 (if (fx>= c need) c (lp (fx* c 2)))))
           (nt (make-u8vector (fx* nc +dev-disp-bytes+) 0))
           (old (expert-slab-coal-ind-state-pf-tape-u8 s)))
      (subu8vector-move! old 0 (u8vector-length old) nt 0)
      (set! (expert-slab-coal-ind-state-pf-tape-u8 s) nt)
      (set! (expert-slab-coal-ind-state-pf-tape-cap s) nc)
      nt)))

;; Cached SMP Concurrent-DAG Template Compiler + O(L) Position Patcher for
;; In-RAM Apple AMX `64x64` MoE Prefill (`B >= 17`).
;; Eliminates per-chunk cold `O(N^2)` re-assembly & DAG re-compilation across
;; multi-chunk long prompts while preserving `0-ULP` parity and strict revision
;; invalidation. Returns `(values sub-u8 sub-nd conc? hit?)`.
(def (expert-slab-coal-ind-compile-pf-template!
       (s : expert-slab-coal-ind-state) (gbufs : :s32vector) (dbufs : :s32vector)
       (enc : graph-tape-encoder) (lvec : :vector) (B : :fixnum)
       (op-start : :fixnum) (op-end : :fixnum) (pos0 : :fixnum)
       (lm? : :boolean) (akb : :fixnum)
       (bkt : :fixnum) (pln : :fixnum) (mtmp : :fixnum)
       (lay-idx-fn : :procedure) (lay-gu-op-fn : :procedure) (lay-merge-lo-fn : :procedure)
       (lay-b-hm-fn : :procedure) (lay-b-ids-fn : :procedure) (lay-b-w-fn : :procedure)
       (lay-b-act-fn : :procedure) (lay-b-ym-fn : :procedure)
       (lay-H-fn : :procedure) (lay-ffe-fn : :procedure) (lay-E-fn : :procedure)
       (lay-K-fn : :procedure) (lay-act-fn : :procedure))
  (let* ((box   (%coal-pf-box s))
         (ht    (vector-ref box 0))
         (rev   (fx+ (object-state-revision (graph-tape-encoder-lib-state enc))
                     (object-state-revision (graph-tape-encoder-tape-state enc))))
         (rw    (graph-tape-encoder-op-rewriter enc))
         (ph    (graph-tape-encoder-post-op-hook enc))
         (rb-fn (graph-tape-encoder-runtime-bufs-fn enc))
         (rb    (and rb-fn (rb-fn)))
         (rb-at (lambda (i) (if (and (vector? rb) (fx> (vector-length rb) i)) (vector-ref rb i) -1)))
         (ws4   (graph-tape-encoder-ws4 enc))
         (dag?  (wavefront-inram-concurrent-dag-enabled?))
         (ckey  (list B op-start op-end lm? akb bkt pln mtmp dag?
                      (and rw (car rw)) (and ph (car ph)) (graph-tape-rewriter-subtags enc)
                      (graph-tape-encoder-shortlist-buf-id enc) (graph-tape-encoder-shortlist-len enc)
                      (graph-tape-encoder-moe-verify-count enc) (graph-tape-encoder-moe-confine-buf-id enc)
                      (rb-at 0) (rb-at 1) (rb-at 3) (rb-at 8)
                      (fx= (u32vector-ref ws4 0) 0) (u32vector-ref ws4 1))))
    (when (or (not (eq? enc (vector-ref box 1))) (not (fx= rev (vector-ref box 2))))
      (hash-clear! ht)
      (vector-set! box 1 enc)
      (vector-set! box 2 rev))
    (let ((ent (hash-get ht ckey)))
      (if ent
        (let ((u (:- (vector-ref ent 0) :u8vector)))
          (apply-tape-pos-patches! u (vector-ref ent 2) (vector-ref ent 3) pos0)
          (vector-set! box 3 (fx+ (vector-ref box 3) 1))
          (values u (:- (vector-ref ent 1) :fixnum) (vector-ref ent 4) #t))
        (let* ((h-bkt (%h-dev bkt))
               (h-pln (%h-dev pln))
               (h-mt  (%h-dev mtmp))
               (p-bkt (expert-slab-coal-ind-state-pso-bkt s))
               (p-rdh (expert-slab-coal-ind-state-pso-redh s))
               (pgv   (expert-slab-coal-ind-state-pso-pf-gu-v s))
               (pdv   (expert-slab-coal-ind-state-pso-pf-dn-v s))
               (m     (vector-length lvec))
               (cur   1)
               (p0-acc '())
               (p1-acc '())
               (ok-tpl? #t)
               (dnodes (make-vector (fxmax 64 (fx* (fx+ m 2) 24)) #f))
               (ensure-dn!
                 (lambda (need)
                   (when (fx> need (vector-length dnodes))
                     (let* ((nc (fxmax need (fx* (vector-length dnodes) 2)))
                            (nv (make-vector nc #f)))
                       (do ((i 0 (fx+ i 1))) ((fx>= i cur))
                         (vector-set! nv i (vector-ref dnodes i)))
                       (set! dnodes nv)))))
               (append-seg!
                 (lambda (tu tn)
                   (when (fx> tn 0)
                     (let* ((boff (fx* cur +dev-disp-bytes+))
                            (tape (%pf-ensure-tape! s (fx+ cur tn)))
                            (snv  (graph-tape-dag-lookup tu)))
                       (ensure-dn! (fx+ cur tn))
                       (subu8vector-move! tu 0 (fx* tn +dev-disp-bytes+) tape boff)
                       (do ((j 0 (fx+ j 1))) ((fx>= j tn))
                         (vector-set! dnodes (fx+ cur j)
                           (if (and (vector? snv) (fx< j (vector-length snv)))
                             (vector-ref snv j)
                             (dag-extract-conservative-node tu j))))
                       (when ok-tpl?
                         (let ((tpl (%coal-find-seg-tpl enc tu)))
                           (if tpl
                             (let ((v0 (compiled-tape-template-pos0-offs (:- tpl compiled-tape-template)))
                                   (v1 (compiled-tape-template-pos0p1-offs (:- tpl compiled-tape-template))))
                               (do ((j 0 (fx+ j 1))) ((fx>= j (u32vector-length v0)))
                                 (set! p0-acc (cons (fx+ boff (u32vector-ref v0 j)) p0-acc)))
                               (do ((j 0 (fx+ j 1))) ((fx>= j (u32vector-length v1)))
                                 (set! p1-acc (cons (fx+ boff (u32vector-ref v1 j)) p1-acc))))
                             (set! ok-tpl? #f))))
                       (set! cur (fx+ cur tn))))))
               (op-c  op-start)
               (eb-all-amx #x80000000))
          (vector-set! box 4 (fx+ (vector-ref box 4) 1))
          (pack-gpu-dispatch-256b! (%pf-ensure-tape! s 1) 0 +dev-disp-use-weights+ 0 0 0 0 0 0 0 '() '())
          (vector-set! dnodes 0 (make-dag-node '() '() #t))
          (do ((idx 0 (fx+ idx 1))) ((fx>= idx m))
            (let* ((lay  (vector-ref lvec idx))
                   (li   (:- (lay-idx-fn lay) :fixnum))
                   (guop (:- (lay-gu-op-fn lay) :fixnum))
                   (mlo  (:- (lay-merge-lo-fn lay) :fixnum))
                   (H    (:- (lay-H-fn lay) :fixnum))
                   (ffe  (:- (lay-ffe-fn lay) :fixnum))
                   (E    (:- (lay-E-fn lay) :fixnum))
                   (K    (:- (lay-K-fn lay) :fixnum))
                   (act  (:- (lay-act-fn lay) :fixnum))
                   (h-hm (%h-dev (:- (lay-b-hm-fn lay) :fixnum)))
                   (h-id (%h-dev (:- (lay-b-ids-fn lay) :fixnum)))
                   (h-tw (%h-dev (:- (lay-b-w-fn lay) :fixnum)))
                   (h-ma (%h-dev (:- (lay-b-act-fn lay) :fixnum)))
                   (h-ym (%h-dev (:- (lay-b-ym-fn lay) :fixnum)))
                   (h-gb (%h-dev (s32vector-ref gbufs li)))
                   (h-db (%h-dev (s32vector-ref dbufs li))))
              (when (fx< op-c guop)
                (let-values (((tu tn _sr) (graph-tape-compile-or-patch-range! enc op-c guop B pos0 #f akb)))
                  (append-seg! tu tn)))
              (let ((tape (%pf-ensure-tape! s (fx+ cur 4))))
                (ensure-dn! (fx+ cur 4))
                ;; 1. GPU-only bucket sort (`all_amx = #x80000000`, `< 0.05 ms`, 0 CPU sync!)
                (pack-gpu-dispatch-256b! tape cur +dev-disp-tg+ p-bkt 1 1 1 32 1 1
                  (list (list 0 h-id) (list 1 h-bkt) (list 7 h-tw) (list 9 h-pln))
                  (list (list 2 B) (list 3 K) (list 4 E) (list 5 ffe) (list 6 H) (list 8 eb-all-amx)))
                (vector-set! dnodes cur
                  (make-dag-node (list (make-dag-access h-id 'all) (make-dag-access h-tw 'all) (make-dag-access h-pln 'all))
                                 (list (make-dag-access h-bkt 'all)) #f))
                ;; 2. Hardware Indirect Apple AMX 64x32 FP32-Acc Gate+Up (`bkt + 48`)
                (pack-gpu-dispatch-256b! tape (fx+ cur 1) +dev-disp-indirect+ (s32vector-ref pgv li) 0 0 0 256 1 1
                  (list (list 0 h-gb) (list 1 h-hm) (list 2 h-bkt) (list 3 h-ma))
                  (list (list 4 H) (list 5 ffe) (list 6 K) (list 7 act))
                  h-bkt 48)
                (vector-set! dnodes (fx+ cur 1)
                  (make-dag-node (list (make-dag-access h-hm 'all) (make-dag-access h-bkt 'all))
                                 (list (make-dag-access h-ma 'all)) #f))
                ;; 3. Hardware Indirect Apple AMX 64x64 FP32-Acc Down -> half mtmp (`bkt + 36`)
                (pack-gpu-dispatch-256b! tape (fx+ cur 2) +dev-disp-indirect+ (s32vector-ref pdv li) 0 0 0 256 1 1
                  (list (list 0 h-db) (list 1 h-ma) (list 2 h-bkt) (list 3 h-mt))
                  (list (list 4 H) (list 5 ffe) (list 6 K))
                  h-bkt 36)
                (vector-set! dnodes (fx+ cur 2)
                  (make-dag-node (list (make-dag-access h-ma 'all) (make-dag-access h-bkt 'all))
                                 (list (make-dag-access h-mt 'all)) #f))
                ;; 4. FP16->FP32 vectorized K-reduction (`mg_moe_down_reduce_h`)
                (pack-gpu-dispatch-256b! tape (fx+ cur 3) +dev-disp-threads+ p-rdh (%ceil-div H 4) B 1 256 1 1
                  (list (list 0 h-mt) (list 1 h-tw) (list 2 h-ym))
                  (list (list 3 H) (list 4 K) (list 5 B)))
                (vector-set! dnodes (fx+ cur 3)
                  (make-dag-node (list (make-dag-access h-mt 'all) (make-dag-access h-tw 'all))
                                 (list (make-dag-access h-ym 'all)) #f))
                (set! cur (fx+ cur 4))
                (set! op-c mlo))))
          (when (fx< op-c op-end)
            (let-values (((tu tn _sr) (graph-tape-compile-or-patch-range! enc op-c op-end B pos0 lm? akb)))
              (append-seg! tu tn)))
          (let* ((raw-u8 (expert-slab-coal-ind-state-pf-tape-u8 s))
                 (p0v    (list->u32vector (reverse p0-acc)))
                 (p1v    (list->u32vector (reverse p1-acc)))
                 (store! (lambda (u nd vp0 vp1 c?)
                           (let ((uc (make-u8vector (fx* nd +dev-disp-bytes+) 0)))
                             (subu8vector-move! u 0 (fx* nd +dev-disp-bytes+) uc 0)
                             (when ok-tpl? (hash-put! ht ckey (vector uc nd vp0 vp1 c?)))
                             (values uc nd c? #f)))))
            (if (and dag? (fx> cur 2))
              (let* ((nv    (make-vector cur #f))
                     (n-cmp (%coal-count-compute-records raw-u8 cur))
                     (par   (and (fx>= cur 48)
                                 (lambda (fn items)
                                   (let* ((v   (list->vector items))
                                          (ln  (vector-length v))
                                          (out (make-vector ln #f)))
                                     (default-ws-pool-for-each-range! 4 ln
                                       (lambda (_wid _scratch lo hi)
                                         (do ((i lo (fx+ i 1))) ((fx>= i hi))
                                           (vector-set! out i (fn (vector-ref v i))))))
                                     (vector->list out))))))
                (do ((k 0 (fx+ k 1))) ((fx>= k cur))
                  (vector-set! nv k (or (vector-ref dnodes k) (dag-extract-conservative-node raw-u8 k))))
                (let-values (((du8 dnd dp0 dp1 nbars nsav)
                              (dag-compile-segmented-concurrent-tape! raw-u8 nv p0v p1v par)))
                  (if (dag-concurrent-profitable? n-cmp (fxmax 0 (fx- (fxmax 0 (fx- n-cmp 1)) nsav)) 10)
                    (begin
                      (vector-set! box 5 (fx+ (vector-ref box 5) 1))
                      (vector-set! box 6 (fx+ (vector-ref box 6) nbars))
                      (vector-set! box 7 (fx+ (vector-ref box 7) nsav))
                      (store! du8 dnd dp0 dp1 #t))
                    (store! raw-u8 cur p0v p1v #f))))
              (store! raw-u8 cur p0v p1v #f))))))))

;; GPU-Only 1-CB Indirect Apple AMX MoE Prefill (`DHT-17`):
;; When `cap >= E` (all experts permanently bound in `e2addr_gu`/`e2addr_dn`) and
;; `17 <= B <= 2048` (`B * K <= 16384`), executes ALL `m` layers in 1 single Metal
;; Command Buffer with ZERO CPU<->GPU router syncs, full `64x64` AMX MoE, and
;; cached SMP concurrent-DAG templates (`O(L)` `pos0` patch on warm chunks!).
(def (expert-slab-prefill-amx-ind-try-submit!
       st (gbufs : :s32vector) (dbufs : :s32vector) prog (enc : graph-tape-encoder)
       (lvec : :vector) (B : :fixnum) (op-start : :fixnum) (op-end : :fixnum)
       (pos0 : :fixnum) (lm? : :boolean) (akb : :fixnum)
       (lay-idx-fn : :procedure) (lay-gu-op-fn : :procedure) (lay-merge-lo-fn : :procedure)
       (lay-b-hm-fn : :procedure) (lay-b-ids-fn : :procedure) (lay-b-w-fn : :procedure)
       (lay-b-act-fn : :procedure) (lay-b-ym-fn : :procedure)
       (lay-H-fn : :procedure) (lay-ffe-fn : :procedure) (lay-E-fn : :procedure)
       (lay-K-fn : :procedure) (lay-act-fn : :procedure))
  (let ((comp? (let ((cf (graph-tape-encoder-oopp-compacted-fn enc))) (and cf (cf)))))
    (if (or comp? (not (expert-slab-coal-ind-state? st)))
      #f
      (let ((s (:- st expert-slab-coal-ind-state)))
        (if (or (not (expert-slab-coal-ind-state-ready? s))
                (not (expert-slab-coal-ind-state-pf-amx-ready? s))
                (fx< B 17) (fx= (vector-length lvec) 0))
          #f
          (let* ((lay0 (vector-ref lvec 0))
                 (H0   (:- (lay-H-fn lay0) :fixnum))
                 (K0   (:- (lay-K-fn lay0) :fixnum))
                 (bkt  (gpu-program-moe-buckets-buf prog))
                 (pln  (gpu-program-plan-buf prog))
                 (need-mt (* B K0 H0 2)))
            (if (or (fx> (fx* B K0) 16384) (fx< bkt 0) (fx< pln 0)
                    (not (fx= (fxand H0 63) 0)))
              #f
              (begin
                (gpu-prog-ensure-moe-tmp-bytes! prog need-mt)
                (if (< (gpu-program-moe-tmp-bytes prog) need-mt)
                  #f
                  (let-values (((sub-u8 sub-nd _conc? _hit?)
                                (expert-slab-coal-ind-compile-pf-template!
                                  s gbufs dbufs enc lvec B op-start op-end pos0 lm? akb
                                  bkt pln (gpu-program-moe-tmp-buf prog)
                                  lay-idx-fn lay-gu-op-fn lay-merge-lo-fn lay-b-hm-fn lay-b-ids-fn
                                  lay-b-w-fn lay-b-act-fn lay-b-ym-fn lay-H-fn lay-ffe-fn
                                  lay-E-fn lay-K-fn lay-act-fn)))
                    (gpu-prog-submit-tape! prog sub-u8 sub-nd
                      (if (and (fx= op-end (gpu-prog-op-count prog))
                               (gpu-program-wave-save-recur-in? prog))
                        1 0))))))))))))
