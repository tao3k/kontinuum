;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Adversarial Refutation Tests (`PB-1..6`, `RED-NEG-PB-1..7`) for:
;;;   - `std/lease/persistent-branch-kv-packstore-closure.ss`
;;;   - `runtime/residency/holographic-branch-kv-packstore.ss`
;;;   - `runtime/residency/holographic-branch-kv-cache.ss`
;;;
;;; Mirrors `PersistentBranchKvPackstoreAndRecurrentCoalesceSafety.lean` and
;;; `IcsPersistentBranchKvPackstoreSpec.lean`.

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/lease/persistent-branch-kv-packstore-closure
        :tao3k/kontinuum/std/lease/holographic-branch-corouting-closure
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-sediment-lifecycle
                 make-physical-emmu-kv-slab-key)
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/emmu-kv-disk-accelerator-port
        :tao3k/kontinuum/runtime/residency/holographic-branch-kv-packstore)

(export persistent-branch-kv-packstore-pbt-test)

(def persistent-branch-kv-packstore-pbt-test
  (test-suite "persistent-branch-kv-packstore-pbt"

    (test-case "PB-1 & RED-NEG-PB-1..3: 6-axis disk hydration isolation & GDN completeness"
      (let* ((k-base (make-pb-persistent-branch-key 101 202 303 404 "abc123" 1 7 1))
             (k-mod  (make-pb-persistent-branch-key 999 202 303 404 "abc123" 1 7 1))
             (k-ten  (make-pb-persistent-branch-key 101 202 303 404 "abc123" 1 8 1))
             (k-bkl  (make-pb-persistent-branch-key 101 202 303 404 "abc123" 1 7 0))
             (k-zul  (make-pb-persistent-branch-key 101 202 303 404 "abc123" 1 7 2)))
        ;; Positive exact 6-axis match with GDN buffers present
        (check (pb-disk-hydrate-key-admissible? k-base k-base 1 #t #t #t 48 180) => #t)
        ;; Positive non-GDN model with 0 recur buffers
        (check (pb-disk-hydrate-key-admissible? k-base k-base 1 #t #t #f 0 180) => #t)
        ;; RED-NEG-PB-1: Cross-model mismatch rejected
        (check (pb-disk-hydrate-key-admissible? k-base k-mod 1 #t #t #t 48 180) => #f)
        ;; Cross-tenant & stale epoch rejected
        (check (pb-disk-hydrate-key-admissible? k-base k-ten 1 #t #t #t 48 180) => #f)
        (check (pb-disk-hydrate-key-admissible? k-base k-base 2 #t #t #t 48 180) => #f)
        ;; RED-NEG-PB-2: GDN-stripped slab onto recurrent model rejected
        (check (pb-disk-hydrate-key-admissible? k-base k-base 1 #t #t #t 0 180) => #f)
        ;; RED-NEG-PB-3: Certificate downgrade rejected
        (check (pb-disk-hydrate-key-admissible? k-bkl k-zul 1 #t #t #f 0 180) => #f)
        ;; Corrupt SHA-256 or failed EMKV2 plan rejected
        (check (pb-disk-hydrate-key-admissible? k-base k-base 1 #f #t #f 0 180) => #f)
        (check (pb-disk-hydrate-key-admissible? k-base k-base 1 #t #f #f 0 180) => #f)))

    (test-case "PB-2 & RED-NEG-PB-4: Dual-Target UMA budget & Direct-to-Live degradation + zero-leak"
      (check (pb-select-hydrate-mount-mode #t 64 256 8) => 'dual-target-single-cb)
      ;; RED-NEG-PB-4: Oversized verified bundle degrades cleanly to direct-live-zero-tier1
      (check (pb-select-hydrate-mount-mode #t 300 256 8) => 'direct-live-zero-tier1)
      (check (pb-select-hydrate-mount-mode #f 64 256 8) => 'reject)
      (check (pb-select-hydrate-mount-mode #t 0 256 8) => 'reject)
      ;; GPU conservation check
      (check (pb-gpu-stage-and-tier1-conserved? 128 128 0 256 256 0) => #t)
      (check (pb-gpu-stage-and-tier1-conserved? 128 64 0 256 256 0) => #f))

    (test-case "PB-3: Dual-tier DRed blast-cone eviction & monotone preservation"
      (check (pb-dred-dual-tier-evict-branch? #t #t) => #t)
      (check (pb-dred-dual-tier-evict-branch? #f #t) => #f)
      (check (pb-dred-dual-tier-evict-branch? #t #f) => #f))

    (test-case "PB-4 & RED-NEG-PB-5: Anchor-Fenced Recurrent Tail Coalescing exactness"
      ;; lcp=0, 5 sections on GDN -> 2 prefill calls (anchor + 4-sec coalesced tail), 3 interior gdn=-1
      (let ((p5 (pb-recurrent-tail-coalesce-plan #t 0 5)))
        (check (pb-recurrent-coalesce-plan-prefill-calls p5) => 2)
        (check (pb-recurrent-coalesce-plan-anchor-snap-taken? p5) => #t)
        (check (pb-recurrent-coalesce-plan-tip-snap-taken? p5) => #t)
        (check (pb-recurrent-coalesce-plan-interior-gdn-slots p5) => 3)
        (check (pb-recurrent-coalesce-plan-total-secs-covered p5) => 5))
      ;; lcp=1, 4 remaining sections on GDN -> 1 single coalesced wave!
      (let ((p4 (pb-recurrent-tail-coalesce-plan #t 1 4)))
        (check (pb-recurrent-coalesce-plan-prefill-calls p4) => 1)
        (check (pb-recurrent-coalesce-plan-anchor-snap-taken? p4) => #f)
        (check (pb-recurrent-coalesce-plan-tip-snap-taken? p4) => #t)
        (check (pb-recurrent-coalesce-plan-total-secs-covered p4) => 4))
      ;; Pure-Attention 6 sections -> 1 coalesced wave
      (let ((pa (pb-recurrent-tail-coalesce-plan #f 0 6)))
        (check (pb-recurrent-coalesce-plan-prefill-calls pa) => 1)
        (check (pb-recurrent-coalesce-plan-total-secs-covered pa) => 6))
      ;; PB-4c: Interior gdn=-1 strictly rejected when require-gdn? = #t
      (check (pb-lcp-boundary-admissible? #t #f) => #f)
      (check (pb-lcp-boundary-admissible? #t #t) => #t))

    (test-case "PB-5 & RED-NEG-PB-6: Partial-Residency Recurrent Split-MoE Cold-FPV anti-tax"
      ;; Qwen4-35B (has-rec?=#t, cap=64 < E=256, cold unseen) -> budget suppressed to 0
      (check (pb-partial-residency-recurrent-cold-fpv-budget #t 64 256 #f 0 16) => 0)
      ;; Warm Trace-JIT hit -> untouched!
      (check (pb-partial-residency-recurrent-cold-fpv-budget #t 64 256 #t 0 16) => 16)
      ;; After calibrated cold hit -> untouched!
      (check (pb-partial-residency-recurrent-cold-fpv-budget #t 64 256 #f 1 16) => 16)
      ;; Dense recurrent (OpenJEV-4B: cap=0) -> untouched!
      (check (pb-partial-residency-recurrent-cold-fpv-budget #t 0 0 #f 0 16) => 16)
      ;; Pure-Attention MoE (Gemma-4-26B: has-rec?=#f) -> untouched!
      (check (pb-partial-residency-recurrent-cold-fpv-budget #f 54 128 #f 0 16) => 16))

    (test-case "PB-6 & RED-NEG-PB-7: Cross-session signed topic sediment co-hydration gate"
      (check (pb-sediment-hydrate-admissible? 111 111 7 7 1 1 40 40 256 256 #t) => #t)
      (check (pb-sediment-hydrate-admissible? 111 222 7 7 1 1 40 40 256 256 #t) => #f)
      (check (pb-sediment-hydrate-admissible? 111 111 7 7 1 2 40 40 256 256 #t) => #f)
      (check (pb-sediment-hydrate-admissible? 111 111 7 8 1 1 40 40 256 256 #t) => #f)
      (check (pb-sediment-hydrate-admissible? 111 111 7 7 1 1 40 30 256 256 #t) => #f)
      (check (pb-sediment-hydrate-admissible? 111 111 7 7 1 1 40 40 256 256 #f) => #f))

    (test-case "Live PackStore disk port round-trip, DRed blast-cone eviction, and POO descriptor"
      (let* ((tmp-dir "/tmp/kontinuum-pb-packstore-pbt")
             (ps      (hc-branch-packstore-open tmp-dir max-entries: 8))
             (port    (hc-branch-kv-packstore-disk-port ps))
             (put-fn  (.@ port put-slab!))
             (get-fn  (.@ port get-slab))
             (k1      (make-physical-emmu-kv-slab-key "m1:a1" "f16-l8-g1-s0" "spine-branch-1" "dom-a"))
             (k2      (make-physical-emmu-kv-slab-key "m1:a1" "f16-l8-g1-s0" "spine-branch-2" "dom-a"))
             (k-other (make-physical-emmu-kv-slab-key "m2:a2" "f16-l8-g1-s0" "spine-branch-1" "dom-a"))
             (pay1    (string->bytes "EMKV2-TEST-PAYLOAD-BRANCH-1"))
             (pay2    (string->bytes "EMKV2-TEST-PAYLOAD-BRANCH-2")))
        (check (string? (put-fn k1 pay1)) => #t)
        (check (string? (put-fn k2 pay2)) => #t)
        (hash-put! (hc-branch-kv-packstore-tracked-keys-ht ps) "b1" (vector k1 '("sec-anchor" "sec-r1")))
        (hash-put! (hc-branch-kv-packstore-tracked-keys-ht ps) "b2" (vector k2 '("sec-anchor" "sec-i1")))
        ;; Round-trip verified & cross-model rejected
        (check (equal? (get-fn k1) pay1) => #t)
        (check (get-fn k-other) => #f)
        ;; Monotone commit (empty blast) evicts 0
        (check (hc-branch-packstore-dred-evict-ids! ps '()) => 0)
        (check (equal? (get-fn k1) pay1) => #t)
        ;; DRed blast on sec-r1 evicts ONLY b1 on disk, preserving orthogonal b2!
        (check (hc-branch-packstore-dred-evict-ids! ps '("sec-r1")) => 1)
        (check (get-fn k1) => #f)
        (check (equal? (get-fn k2) pay2) => #t)
        ;; Clean close & POO descriptor check
        (check (hc-branch-packstore-close! ps #f) => 0)
        (check (.@ PersistentBranchKvPackstoreClosure. feature-name) => 'persistent-branch-kv-packstore-and-recurrent-coalesce-closure)
        (check (.@ HolographicBranchKvPackstore. feature-name) => 'persistent-tier2-branch-kv-packstore)))))
