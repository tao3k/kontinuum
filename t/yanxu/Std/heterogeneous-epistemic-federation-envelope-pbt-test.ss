;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Live `LeanPoo.FFI` Verification for RFC-0010 (`01.10`):
;;; Cross-Architecture Two-Sort Byzantine Epistemic Federation Over `32 MiB` Staging Ring.

(import :std/test
        (only-in :clan/poo/object .o .@ .mix)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter)

(export heterogeneous-epistemic-federation-envelope-pbt-test)

(def (lcg-step (s : :integer)) => :integer
  (bitwise-and (+ (* s 6364136223846793005) 1442695040888963407)
               #xFFFFFFFFFFFFFFFF))

(def heterogeneous-epistemic-federation-envelope-pbt-test
  (test-suite "RFC-0010 Two-Sort Byzantine Epistemic Federation & Zero-Trust Re-Anchor Laws"

    (test-case "Section 1: POO CLOS-MOP contract & 48.02 64B header four-bucket bounds"
      (check (engine-contract-admissible? EpistemicEnvelopeContractMixin. 'audit) => #t)
      (let ((forged-hdr (.mix (.o envelope-header-bytes: 32) EpistemicEnvelopeContractMixin.)))
        (check (engine-contract-admissible? forged-hdr 'audit) => #f))
      (check (staging-bucket-capacity-bytes 0) => 4096)
      (check (staging-bucket-capacity-bytes 1) => 65536)
      (check (staging-bucket-capacity-bytes 2) => 1048576)
      (check (staging-bucket-capacity-bytes 3) => 8388608)
      (check (staging-bucket-capacity-bytes 4) => 0)
      ;; Exact 4032 + 64 = 4096 fits Bucket 0; 4033 + 64 = 4097 rejected fail-closed!
      (check (two-sort-envelope-structural-admissible?
               'universal 0 'canonical-utf8-ast-proof 4032 #t 80 105
               151936 262144 111 222 333 444) => #t)
      (check (two-sort-envelope-structural-admissible?
               'universal 0 'canonical-utf8-ast-proof 4033 #t 80 105
               151936 262144 111 222 333 444) => #f))

    (test-case "Section 2: 256-trial cross-architecture invariance, 0% forgery & 0% honest false slashing"
      ;; Cross-vocab raw token ID MUST be rejected; canonical UTF-8 AST MUST pass across ANY vocab/dim!
      (check (two-sort-envelope-structural-admissible?
               'universal 0 'raw-token-or-kv 220 #t 40 105
               151936 262144 111 222 333 444) => #f)
      ;; Isomorphic Bucket-3 takeover rejects mismatched weight Merkle root
      (check (two-sort-envelope-structural-admissible?
               'isomorphic 3 'quaternary-cut-slab 4194304 #t 40 105
               262144 262144 111 222 333 333) => #f)
      (check (two-sort-envelope-structural-admissible?
               'isomorphic 3 'quaternary-cut-slab 4194304 #t 40 105
               262144 262144 222 222 333 333) => #t)
      (let lp ((trial 0) (seed 314159))
        (when (fx< trial 256)
          (let* ((s1 (lcg-step seed))
                 (s2 (lcg-step s1))
                 (s3 (lcg-step s2))
                 (v-send (+ 32000 (modulo s1 250000)))
                 (v-recv (+ 32000 (modulo s2 250000)))
                 (eps-hw 15)
                 (forged-margin (- -31 (modulo s3 400)))
                 (honest-tie (- (modulo s2 61) 30))
                 (clear-margin (+ 31 (modulo s1 300)))
                 ;; Spoofed `claimed-risk = 10 <= 105` with strongly negative margin MUST be slashed!
                 (vd-forge (zero-trust-envelope-verify-verdict
                             'universal 0 'canonical-utf8-ast-proof 284 #t
                             10 105 v-send v-recv 11 99 22 88 #f #f forged-margin eps-hw))
                 ;; Honest cross-silicon FP16/BF16 drift inside `[-30, +30]` MUST NEVER be slashed!
                 (vd-tie (zero-trust-envelope-verify-verdict
                           'universal 0 'canonical-utf8-ast-proof 284 #t
                           64 105 v-send v-recv 11 99 22 88 #f #f honest-tie eps-hw))
                 ;; Clear `> 2*eps_hw` margin mounts directly at 0 GPU waves!
                 (vd-clear (zero-trust-envelope-verify-verdict
                             'universal 0 'canonical-utf8-ast-proof 284 #t
                             64 105 v-send v-recv 11 99 22 88 #f #f clear-margin eps-hw)))
            (check vd-forge => 'slash-byzantine)
            (check (not (eq? vd-tie 'slash-byzantine)) => #t)
            (check vd-clear => 'mount-zero-gpu)
            (lp (fx+ trial 1) s3)))))

    (test-case "Section 3: Bucket 3 Ping-Pong SIGKILL slot disjointness & live LeanPoo.FFI closePending"
      (check (ping-pong-takeover-next-slot 0) => 1)
      (check (ping-pong-takeover-next-slot 1) => 0)
      (check (ping-pong-takeover-next-generation 5 3) => 6)
      (let* ((cap (make-native-leanpoo-proof-kernel-capability))
             (obl-tbl (leanpoo-make-u64-table (.@ EpistemicEnvelopeContractMixin. obligation-dep-masks)))
             (c3-h (leanpoo-make-c3-graph
                     '(("StagingRingContractBase")
                       ("UniversalEpistemicSortMixin" "StagingRingContractBase")
                       ("IsomorphicCutSortMixin" "StagingRingContractBase")
                       ("ZeroTrustReanchorFirewallMixin" "StagingRingContractBase")
                       ("PingPongTakeoverMixin" "StagingRingContractBase")
                       ("HeterogeneousEpistemicFederationProto"
                        "UniversalEpistemicSortMixin" "IsomorphicCutSortMixin"
                        "ZeroTrustReanchorFirewallMixin" "PingPongTakeoverMixin")))))
        (with-formal-proof-kernel-capability cap
          (lambda ()
            (check (formal-proof-kernel-linearize-inheritance
                     "HeterogeneousEpistemicFederationProto" c3-h)
                   => '(ok "HeterogeneousEpistemicFederationProto"
                           "UniversalEpistemicSortMixin"
                           "IsomorphicCutSortMixin"
                           "ZeroTrustReanchorFirewallMixin"
                           "PingPongTakeoverMixin"
                           "StagingRingContractBase"))
            (let* ((full (.@ EpistemicEnvelopeContractMixin. full-obligation-mask))
                   (ubit (.@ EpistemicEnvelopeContractMixin. universal-sort-bit))
                   (pend (formal-proof-kernel-pending-mask obl-tbl ubit)))
              (check pend => #b0001)
              (check (formal-proof-kernel-close-pending-mask full full pend ubit) => #b1111)
              (check (formal-proof-kernel-close-pending-mask full full pend 0) => 0))))))))
