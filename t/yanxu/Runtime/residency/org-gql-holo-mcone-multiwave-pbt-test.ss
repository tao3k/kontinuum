;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hermetic Adversarial Metal 3 Silicon PBT for Closed-Loop `OrgContext` x `ISO GQL` x
;;; `HolographicMoeCoRouter.` (`Plane 0` Write-Back & Cross-Tenant Fence) x
;;; Multi-Wave Causal `:AFTER:` `M-Cone` (`W <= 16`) x Monotone Causal Prefix-Chain
;;; `EMUU-KV` + `GDN` Snapshot Reuse (`Theorems MC-1a..MC-1e, MW-2a..MW-2d, MW-3a..MW-3c`
;;; & `[RED-NEG-MW-1..4]`).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/holographic-moe-corouter
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/holographic-corouting
        :tao3k/kontinuum/runtime/residency/epistemic-chat-ics-emmu-kv-store
        :tao3k/kontinuum/runtime/residency/epistemic-chat-emmu-kv-gdn-chain
        :tao3k/kontinuum/runtime/residency/epistemic-chat-ics-emmu-kv
        :tao3k/kontinuum/runtime/residency/holographic-corouting-bridge
        :tao3k/kontinuum/runtime/residency/epistemic-chat-org-gql-mcone)

(export org-gql-holo-mcone-multiwave-pbt-test)

(def (%mk-sec id stratum rank after-ids (dig-suffix ""))
  (let ((txt (string-append "* " id "\nBody " id dig-suffix "\n")))
    (make-ics-org-section-slice
      id "test/multiwave.org" stratum rank after-ids 'l3
      (string-append "dig-" id dig-suffix)
      (string-append "raw-" id dig-suffix)
      0 (string-length txt) txt)))

(def (%build-synth-moe-prog (n-layers : :fixnum) (n-experts : :fixnum) (top-k : :fixnum))
  (let ((prog (gpu-prog-create #f 256)))
    (do ((l 0 (+ l 1))) ((>= l n-layers))
      (let ((log-b (gpu-prog-alloc-raw-buf! prog (* 16 n-experts 4) 0))
            (id-b  (gpu-prog-alloc-raw-buf! prog (* 16 top-k 4) 0))
            (w-b   (gpu-prog-alloc-raw-buf! prog (* 16 top-k 4) 0)))
        (gpu-prog-append-op!
          prog +mg-op-router-topk+
          (list log-b id-b w-b 0)
          '()
          (list 256 n-experts top-k 0)
          '())))
    prog))

(def org-gql-holo-mcone-multiwave-pbt-test
  (test-suite "OrgContext x ISO GQL Multi-Wave Plane-0 Fence & GDN Prefix-Chain Metal 3 PBT"

    (test-case "MC-1a/1b/1c & [RED-NEG-MW-2]: GDN prefix-chain keys are non-commutative and hit warm same-order while blocking sibling swap & cross-tenant"
      (let* ((ekv (open-epistemic-chat-emmu-kv #f verify-track: 'measure-conserving-splice))
             (t-a (make-default-ics-tenant-scope domain-id: "tenant/alpha"))
             (t-b (make-default-ics-tenant-scope domain-id: "tenant/beta"))
             (anc (%mk-sec "sec-anc" 0 0 '()))
             (s1  (%mk-sec "sec-1" 1 1 '()))
             (s2  (%mk-sec "sec-2" 1 2 '()))
             (s3  (%mk-sec "sec-3" 1 3 '())))
        (dynamic-wind
          void
          (lambda ()
            (check (.@ EmmuKvGdnPrefixChain. zero-ulp-exact?) => #t)
            (check (.@ EmmuKvGdnPrefixChain. max-gdn-snapshots) => 3)
            ;; Theorem MC-1a: swapping (s1, s2) produces strictly distinct chain digests!
            (let-values (((ad1 cp12) (ics-gdn-compute-chain-keys anc (list s1 s2 s3)))
                         ((_ad cp21) (ics-gdn-compute-chain-keys anc (list s2 s1 s3))))
              (check (not (string=? (cdr (list-ref cp12 0)) (cdr (list-ref cp21 0)))) => #t)
              (check (not (string=? (cdr (list-ref cp12 1)) (cdr (list-ref cp21 1)))) => #t)
              ;; Publish Anchor + cumulative chain links for Tenant A
              (let ((b0 (epistemic-chat-emmu-kv-publish-slot! ekv t-a "sec-anc" ad1 ad1 0 '(1 2) 2 #f 0 64))
                    (b1 (epistemic-chat-emmu-kv-publish-slot! ekv t-a "sec-1" ad1 (cdr (list-ref cp12 0)) 1 '(3 4) 2 #f -1 64))
                    (b2 (epistemic-chat-emmu-kv-publish-slot! ekv t-a "sec-2" ad1 (cdr (list-ref cp12 1)) 1 '(5 6) 2 #f 1 64))
                    (b3 (epistemic-chat-emmu-kv-publish-slot! ekv t-a "sec-3" ad1 (cdr (list-ref cp12 2)) 1 '(7 8) 2 #f 2 64)))
                (check (and b0 b1 b2 b3 #t) => #t)
                ;; Warm same-order lookup hits full chain (`mode-0-prefix-chain`, 3/3 siblings hit!)
                (let ((p-warm (epistemic-chat-emmu-kv-plan-gdn-prefix-chain
                                ekv anc (list s1 s2 s3) t-a #f #f)))
                  (check (ics-emmu-kv-turn-plan-admitted? p-warm) => #t)
                  (check (ics-emmu-kv-turn-plan-mode p-warm) => 'mode-0-prefix-chain)
                  (check (ics-emmu-kv-turn-plan-hit-section-ids p-warm) => '("sec-1" "sec-2" "sec-3"))
                  (check (ics-emmu-kv-turn-plan-miss-section-ids p-warm) => '()))
                ;; [RED-NEG-MW-2] Swapped sibling order `(s2, s1, s3)` MUST fail closed to Anchor (`mode-0-prefix`)!
                (let ((p-swap (epistemic-chat-emmu-kv-plan-gdn-prefix-chain
                                ekv anc (list s2 s1 s3) t-a #f #f)))
                  (check (ics-emmu-kv-turn-plan-mode p-swap) => 'mode-0-prefix)
                  (check (ics-emmu-kv-turn-plan-hit-section-ids p-swap) => '())
                  (check (ics-emmu-kv-turn-plan-miss-section-ids p-swap) => '("sec-2" "sec-1" "sec-3")))
                ;; Cross-tenant lookup MUST fail closed to `'cold-prefill` with `tenant-rejects > 0`!
                (let ((p-tb (epistemic-chat-emmu-kv-plan-gdn-prefix-chain
                              ekv anc (list s1 s2 s3) t-b #f #f)))
                  (check (ics-emmu-kv-turn-plan-mode p-tb) => 'cold-prefill)
                  (check (> (ics-emmu-kv-turn-plan-rejected-tenant-hits p-tb) 0) => #t))
                ;; Mid-chain DRed invalidation of `sec-2` stops hit cleanly at `sec-1` (`0` stale downstream hit)!
                (check (epistemic-chat-emmu-kv-dred-invalidate! ekv (ics-emmu-kv-slot-binding-slot-id b2) 1) => #t)
                (let ((p-dred (epistemic-chat-emmu-kv-plan-gdn-prefix-chain
                                ekv anc (list s1 s2 s3) t-a #f #f)))
                  (check (ics-emmu-kv-turn-plan-mode p-dred) => 'mode-0-prefix-chain)
                  (check (ics-emmu-kv-turn-plan-hit-section-ids p-dred) => '("sec-1"))
                  (check (ics-emmu-kv-turn-plan-miss-section-ids p-dred) => '("sec-2" "sec-3"))))))
          (lambda ()
            (epistemic-chat-emmu-kv-close! ekv)))))

    (test-case "MW-2a/2b/2c & [RED-NEG-MW-1]: Real Metal 3 Plane-0 Org Hologram write-back and fail-closed cross-tenant GPU clear"
      (let* ((prog (gpu-prog-create #f 256))
             (moe  (%build-synth-moe-prog 6 32 4))
             (cr-d (holographic-moe-corouter-discover! prog certificate: BoundedKlCert.))
             (cr-m (holographic-moe-corouter-discover! moe certificate: BoundedKlCert.))
             (hbr  (open-holographic-corouting-bridge prog-opt: moe moe-corouter-opt: cr-m))
             (t-a  (make-default-ics-tenant-scope domain-id: "tenant/alpha"))
             (t-b  (make-default-ics-tenant-scope domain-id: "tenant/beta")))
        (dynamic-wind
          void
          (lambda ()
            ;; Theorem MW-2b: Dense model auto-excludes with `0 B` GPU alloc!
            (check (holographic-moe-corouter-supported? cr-d) => #f)
            (check (holographic-moe-corouter-mask-buf-bytes cr-d) => 0)
            ;; MoE model discovers 6 layers and supports Plane 0 + SLC ring!
            (check (holographic-moe-corouter-supported? cr-m) => #t)
            (let* ((coords '((0 . 3) (0 . 7) (1 . 11) (2 . 5) (3 . 19) (4 . 2) (5 . 27)))
                   (smeta  '(("sec-alpha" "anc-1" "dig-a" "raw-a" (2 3 4))))
                   (dist   (holographic-bridge-distill-turn!
                             hbr smeta tenant: t-a caller-cert: BoundedKlCert.
                             observed-coords-override: coords)))
              ;; Theorem MW-2c: Distilled hologram strictly `<= 128 B`!
              (check (<= (holographic-distill-receipt-max-wire-bytes dist) 128) => #t)
              ;; Turn 2 for Tenant A wakes Plane 0 cleanly on GPU!
              (let ((w-a (holographic-bridge-wake-and-prefetch!
                           hbr '(("sec-alpha" . "dig-a"))
                           tenant: t-a caller-cert: BoundedKlCert.)))
                (check (holographic-corouting-plan-admitted? (holographic-wake-receipt-plan w-a)) => #t)
                (check (holographic-moe-corouter-holo-active? cr-m) => #t)
                (check (holographic-moe-corouter-holo-coord-count cr-m) => 7)
                (let ((slc0 (holographic-moe-corouter-slc-ring-clears cr-m)))
                  ;; [RED-NEG-MW-1]: Tenant B attempts wake -> MUST reject AND clear Plane 0 + SLC ring on GPU!
                  (let ((w-b (holographic-bridge-wake-and-prefetch!
                               hbr '(("sec-alpha" . "dig-a"))
                               tenant: t-b caller-cert: BoundedKlCert.)))
                    (check (holographic-corouting-plan-admitted? (holographic-wake-receipt-plan w-b)) => #f)
                    (check (> (holographic-corouting-plan-tenant-rejects (holographic-wake-receipt-plan w-b)) 0) => #t)
                    (check (holographic-moe-corouter-holo-active? cr-m) => #f)
                    (check (holographic-moe-corouter-holo-coord-count cr-m) => 0)
                    (check (> (holographic-moe-corouter-slc-ring-clears cr-m) slc0) => #t))))))
          (lambda ()
            (holographic-bridge-close! hbr)
            (holographic-moe-corouter-free! cr-m)
            (holographic-moe-corouter-free! cr-d)
            (gpu-prog-close! moe)
            (gpu-prog-close! prog)))))

    (test-case "MW-3a/3b & [RED-NEG-MW-3]: W=16 multi-wave :AFTER: stratification and minimal causal-ancestor handoff filter"
      (let* ((w0-secs (let lp ((i 1) (acc '()))
                        (if (> i 16) (reverse acc)
                          (lp (+ i 1) (cons (%mk-sec (string-append "sub-" (number->string i)) 1 i '()) acc)))))
             (syn-a   (%mk-sec "synth-a" 1 17 '("sub-1" "sub-4")))
             (syn-b   (%mk-sec "synth-b" 1 18 '("sub-9" "sub-16")))
             (all-s   (append w0-secs (list syn-a syn-b))))
        (let-values (((ok? why waves) (org-gql-stratify-antichain-waves all-s)))
          (check ok? => #t)
          (check why => 'stratified-antichain-waves)
          (check (length waves) => 2)
          (check (length (car waves)) => 16)
          (check (map ics-org-section-slice-id (cadr waves)) => '("synth-a" "synth-b"))
          ;; Minimal causal-ancestor handoff for `syn-a` ONLY includes `sub-1` and `sub-4` (excludes 14 siblings!)
          (let* ((w0-outs (map (lambda (s) (cons (ics-org-section-slice-id s) "verified")) w0-secs))
                 (filt-a  (org-gql-filter-causal-ancestors (list syn-a) all-s w0-outs))
                 (filt-ab (org-gql-filter-causal-ancestors (list syn-a syn-b) all-s w0-outs)))
            (check (map car filt-a) => '("sub-1" "sub-4"))
            (check (map car filt-ab) => '("sub-1" "sub-4" "sub-9" "sub-16"))))))
    ))
