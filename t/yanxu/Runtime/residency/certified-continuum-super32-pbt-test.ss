;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Red-Blue Verification Suite for Law 7 (Certified Precision-
;;; Continuum & Exact-Annihilation Unity) and Single-CB Anchor-First Certified
;;; Super32 Attention (`certified-continuum-super32-pbt-test.ss`).

(import :std/test
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
        :tao3k/kontinuum/runtime/epistemic-attention/objects
        :tao3k/kontinuum/runtime/epistemic-attention/six-law-routing
        :tao3k/kontinuum/runtime/epistemic-attention/interface
        :tao3k/kontinuum/runtime/oopp-prefill/six-law-prefill
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/super-block-certified-attn-ast)

(export certified-continuum-super32-pbt-test)

(def (%has-substr? (hay : :string) (ndl : :string)) => :boolean
  (let ((hl (string-length hay))
        (nl (string-length ndl)))
    (if (fx> nl hl)
      #f
      (let lp ((i 0))
        (cond
          ((fx> (fx+ i nl) hl) #f)
          ((string=? (substring hay i (fx+ i nl)) ndl) #t)
          (else (lp (fx+ i 1))))))))

(def certified-continuum-super32-pbt-test
  (test-suite "Law 7 Certified Precision-Continuum & Anchor-First Super32 PBT"

    (test-case "Theorem C-2 & [RED-NEG-C-1]: ZeroUlpExactCert DOES admit Anchor-First Certified Super32 (Dual Mode abolished)"
      (let* ((seq-len 2048)
             (cut0 (cert-effective-super32-cutoff ZeroUlpExactCert. seq-len))
             (cutA (cert-effective-super32-cutoff ArgmaxInvariantCert. seq-len))
             (cutK (cert-effective-super32-cutoff BoundedKlCert. seq-len)))
        ;; Continuous monotonicity across the lattice (`Theorem C-6` & `Theorem C-9`)
        (check (fl>= cut0 cutA) => #t)
        (check (fl>= cutA cutK) => #t)
        (check (fl> cutK 0.0) => #t)
        (check (fl>= (cert-effective-super32-z-alpha ZeroUlpExactCert.)
                     (cert-effective-super32-z-alpha ArgmaxInvariantCert.)) => #t)
        (check (fl>= (cert-effective-super32-z-alpha ArgmaxInvariantCert.)
                     (cert-effective-super32-z-alpha BoundedKlCert.)) => #t)
        ;; `ZeroUlpExactCert.` (`eps = 0`) IS admitted on long global linear KV!
        (check (cert-admit-anchor-first-super32?
                 ZeroUlpExactCert. 0 1 0 seq-len 4096 2 2 5 5 1 1 seq-len cut0 65536 4096)
               => #t)
        ;; `[RED-NEG-C-5]`: under-safe cutoff under `ZeroUlpExactCert.` MUST fail closed!
        (check (cert-admit-anchor-first-super32?
                 ZeroUlpExactCert. 0 1 0 seq-len 4096 2 2 5 5 1 1 seq-len (fl- cut0 5.0) 65536 4096)
               => #f)
        ;; `[RED-NEG-C-4]`: SWA layer (`swa > 0`) MUST be excluded fail-closed!
        (check (cert-admit-anchor-first-super32?
                 ZeroUlpExactCert. 1024 1 0 seq-len 4096 2 2 5 5 1 1 seq-len cut0 65536 4096)
               => #f)
        ;; Maxwell short-context bypass (`n_blocks = 4 <= 2 + 2 + 2`)
        (check (cert-admit-anchor-first-super32?
                 ZeroUlpExactCert. 0 1 0 128 4096 2 2 5 5 1 1 128 cut0 65536 4096)
               => #f)
        ;; Stale compaction epoch MUST fail closed
        (check (cert-admit-anchor-first-super32?
                 BoundedKlCert. 0 1 0 seq-len 4096 2 2 5 5 2 1 seq-len cutK 65536 4096)
               => #f)))

    (test-case "Theorem C-8: Continuous custom certificates & exact KV BPAT accounting"
      (let* ((c-tight (make-argmax-invariant-cert eps-mass: 1.0e-4))
             (c-kl    (make-bounded-kl-cert delta: 0.05))
             (cut-t   (cert-effective-super32-cutoff c-tight 4096))
             (cut-k   (cert-effective-super32-cutoff c-kl 4096))
             (full-b  (* 128 65536))
             (eff-b   (cert-effective-kv-bpat-bytes #t 128 96 65536 4096)))
        (check (information-certificate? c-tight) => #t)
        (check (information-certificate? c-kl) => #t)
        (check (fl>= cut-t cut-k) => #t)
        ;; Effective BPAT includes BOTH evaluated KV + full `[K_min, K_max]` envelope!
        (check (< eff-b full-b) => #t)
        (check eff-b => (+ (* 32 65536) (* 128 4096)))
        ;; Non-admitted bypass pays flat KV with `0` extra observer bytes
        (check (cert-effective-kv-bpat-bytes #f 128 96 65536 4096) => full-b)))

    (test-case "Mental-model purification: scale-free EpistemicAttention & POO OOPP certificate dispatch"
      ;; Scale-free blocks beyond old 2048 ceiling (e.g., 100,000 Super32 blocks = 3.2M toks)
      ;; and Gemma-4 `head-dim = 512` now admitted cleanly with zero hardcoded caps!
      (check (.call SuperWarpSparseAttention. .plan-ok? 1 16 2 100000 512 1) => #t)
      (let ((hrs (plan-head-role-split 16 2 100000 2 2 3)))
        (check (head-role-split-plan-n-blocks hrs) => 100000)
        (check (< (head-role-split-plan-kv-bpat-bps hrs) 10000) => #t))
      ;; OOPP compaction uses `InformationCertificate.` directly (no Dual Mode required!)
      (let ((d-exact (six-law-evaluate-oopp-prefill ZeroUlpExactCert. #f 512 64 32 96 4000))
            (d-kl    (six-law-evaluate-oopp-prefill BoundedKlCert. #f 512 64 32 96 4000))
            (d-slab  (six-law-evaluate-oopp-prefill BoundedKlCert. #t 512 64 32 96 4000)))
        (check (six-law-oopp-decision-compaction-admitted? d-exact) => #f)
        (check (six-law-oopp-decision-compaction-admitted? d-kl) => #t)
        (check (six-law-oopp-decision-compaction-admitted? d-slab) => #f))
      ;; Sealed scope exports the entire Law 7 certificate lattice
      (let* ((core (.@ EpistemicAttention core))
             (exps (.@ core exports))
             (pros (.@ exps prototypes)))
        (check (information-certificate? (.@ pros zero-ulp-exact-cert)) => #t)
        (check (information-certificate? (.@ pros argmax-invariant-cert)) => #t)
        (check (information-certificate? (.@ pros bounded-kl-cert)) => #t)))

    (test-case "5-backend tile-lang AST emits incremental envelope + Anchor-First Certified Super32 kernels"
      (let ((msl (emit-gqa-certified-super32-f16-msl)))
        (check (string? msl) => #t)
        (check (%has-substr? msl "kont_gqa_certified_env_range_f16") => #t)
        (check (%has-substr? msl "kont_gqa_certified_super32_f16_d128") => #t)
        (check (%has-substr? msl "kont_gqa_certified_super32_f16_d256") => #t)
        (check (%has-substr? msl "kont_gqa_certified_super32_f16_d512") => #t)
        (check (%has-substr? msl "kont_gqa_certified_super32_f16_generic") => #t)
        (check (%has-substr? msl "cs32_is_org") => #t)
        (check (%has-substr? msl "anchor_mask") => #t)
        (check (%has-substr? msl "blk_crest") => #t)
        (check (%has-substr? msl "crest_head") => #t)))

    (test-case "Theorems C-12 & C-13: Per-block Crest Factor needle elevation & model-blind Topology Union Bound"
      ;; Single-needle block (`sqrt(31) ≈ 5.568`) elevates `z_alpha = 2.5 -> 5.568`
      (check (fl> (cert-crest-effective-z-alpha 2.5 5.568) 5.56) => #t)
      ;; Flat background block (`crest = 1.4`) stays at `z_alpha = 2.5`
      (check (fl= (cert-crest-effective-z-alpha 2.5 1.4) 2.5) => #t)
      ;; Recurrent dual-channel topology (`32L / 8G, has-recurrent = #t`): `amp = 1.0`
      (check (fl= (cert-topology-union-divisor 32 8 #t 0.0625 256) 1.0) => #t)
      (check (fl= (cert-topology-adapted-eps-mass BoundedKlCert. 32 8 #t 0.0625 256) 2.0e-2) => #t)
      ;; SWA-island non-recurrent topology (`30L / 5G, scale = 1.0, D = 512`): `amp > 20.0`, tightens `BoundedKl` below `1e-3`!
      (let* ((div-swa (cert-topology-union-divisor 30 5 #f 1.0 512))
             (eps-swa (cert-topology-adapted-eps-mass BoundedKlCert. 30 5 #f 1.0 512)))
        (check (fl> div-swa 20.0) => #t)
        (check (fl< eps-swa 1.0e-3) => #t)
        (check (fl> eps-swa 0.0) => #t))
      ;; ZeroUlpExactCert. invariant (`0.0 -> 0.0`) under ANY topology!
      (check (fl= (cert-topology-adapted-eps-mass ZeroUlpExactCert. 30 5 #f 1.0 512) 0.0) => #t))))
