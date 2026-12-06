;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0106 Red-Team / Blue-Team & Q8_0 ARM64 I8MM Speculative Tree Qualification Suite:
;;;   Causal Speculative Tree DAG + Zero-Rollback Prefix Commit + Q8_0 I8MM GDN State.

(import :std/test
        :tao3k/kontinuum/csrc/ffi-platform
        :tao3k/kontinuum/runtime/substrate-bridge/substrate-bridge
        :tao3k/kontinuum/runtime/wave-pipeline/dynamic-pipeline
        :tao3k/kontinuum/runtime/emmu/spec-tree-verify)

(export emmu-spec-tree-gdn-redteam-test)

(def (%raises? thunk) => :boolean
  (with-catch (lambda (_e) #t)
              (lambda () (thunk) #f)))

(def (%f32-exact-eq? (a : :f32vector) (b : :f32vector)) => :boolean
  (let ((n (f32vector-length a)))
    (let lp ((i 0 :- :fixnum)) => :boolean
      (cond ((fx>= i n) #t)
            ((fl= (f32vector-ref a i) (f32vector-ref b i)) (lp (fx+ i 1)))
            (else #f)))))

(def (%u8-exact-eq? (a : :u8vector) (b : :u8vector)) => :boolean
  (let ((n (u8vector-length a)))
    (let lp ((i 0 :- :fixnum)) => :boolean
      (cond ((fx>= i n) #t)
            ((fx= (u8vector-ref a i) (u8vector-ref b i)) (lp (fx+ i 1)))
            (else #f)))))

(def (%f32-copy (a : :f32vector)) => :f32vector
  (let* ((n (f32vector-length a))
         (c (make-f32vector n 0.0)))
    (let lp ((i 0 :- :fixnum))
      (when (fx< i n)
        (f32vector-set! c i (f32vector-ref a i))
        (lp (fx+ i 1))))
    c))

(def (%u8-copy (a : :u8vector)) => :u8vector
  (let* ((n (u8vector-length a))
         (c (make-u8vector n 0)))
    (let lp ((i 0 :- :fixnum))
      (when (fx< i n)
        (u8vector-set! c i (u8vector-ref a i))
        (lp (fx+ i 1))))
    c))

(def emmu-spec-tree-gdn-redteam-test
  (test-suite "ADR-0106 EMMU Multi-Token Speculative Tree Verify & Q8_0 I8MM GDN"

    (test-case "C substrate advertises CAP_EMMU_SPEC_TREE_I8MM_GDN with policy_bits == 0"
      (let ((caps (active-substrate-caps)))
        (check (substrate-caps-valid? caps) => #t)
        (check (substrate-caps-policy-bits caps) => 0)
        (check (substrate-has-emmu-spec-tree-i8mm-gdn?) => #t)))

    (test-case "Red-Team RT-1 & RT-3: Causal DAG validation, future-leak rejection, and cross-tenant isolation"
      ;; Valid branching 8-node tree:
      ;;   0 -> 1 -> 3 -> 6
      ;;   0 -> 2 -> 4 -> 7
      ;;   1 -> 5
      (let* ((par   (u32vector 0 0 0 1 2 1 3 4))
             (topo  (make-spec-tree-topology-from-parents par))
             (draft (u32vector 99 10 20 30 40 50 60 70))
             (tgt   (u32vector 10 30 99 60 99 99 888 99)))
        ;; Deepest verified path: 0 -> 1 -> 3 -> 6 (accept_len = 4, bonus = 888)
        (let ((r (verify-emmu-spec-tree-prefix! topo draft tgt 42 42)))
          (check (emmu-spec-tree-receipt-accept-len r) => 4)
          (check (emmu-spec-tree-receipt-bonus-tok r) => 888)
          (let ((p (emmu-spec-tree-receipt-accept-path r)))
            (check (u32vector-ref p 0) => 0)
            (check (u32vector-ref p 1) => 1)
            (check (u32vector-ref p 2) => 3)
            (check (u32vector-ref p 3) => 6)))
        ;; RT-1: Cyclic / forward parent rejected fail-closed
        (check (%raises? (lambda () (make-spec-tree-topology-from-parents (u32vector 0 2 0 1)))) => #t)
        (check (%raises? (lambda () (make-spec-tree-topology-from-parents (u32vector 0 1 0 1)))) => #t)
        ;; RT-1: Tampered future-leak bitmask rejected directly by C verifier
        (let* ((bad-mask (u16vector #x1 #x13 #x5 #xB #x15 #x23 #x4B #x95)) ;; node 1 leaks bit 4!
               (bad-topo (make-emmu-spec-tree-topology 8 par bad-mask)))
          (check (%raises? (lambda () (verify-emmu-spec-tree-prefix! bad-topo draft tgt 42 42))) => #t))
        ;; RT-3: Cross-tenant mismatch & zero domain rejected fail-closed
        (check (%raises? (lambda () (verify-emmu-spec-tree-prefix! topo draft tgt 42 43))) => #t)
        (check (%raises? (lambda () (verify-emmu-spec-tree-prefix! topo draft tgt 0 0))) => #t)
        ;; RT-2: Root token mismatch strictly drops accept_len to 1 (bonus = tgt[0])
        (let* ((tgt-miss (u32vector 777 30 99 60 99 99 888 99))
               (r-miss   (verify-emmu-spec-tree-prefix! topo draft tgt-miss 42 42)))
          (check (emmu-spec-tree-receipt-accept-len r-miss) => 1)
          (check (emmu-spec-tree-receipt-bonus-tok r-miss) => 777))))

    (test-case "Red-Team RT-2 & RT-4: Zero-rollback Q8_0 GDN commit, rejected-branch immunity, and 1W == 8W 0-ULP"
      (let* ((nh 32) (K 8) (dk 128) (dv 128)
             (par   (u32vector 0 0 0 1 2 1 3 4))
             (topo  (make-spec-tree-topology-from-parents par))
             (s-sz  (fx* nh (fx* dv dk)))
             (sc-sz (fx* nh dv))
             (q-sz  (fx* nh (fx* K dk)))
             (v-sz  (fx* nh (fx* K dv)))
             (ab-sz (fx* nh K))
             (sf32  (make-f32vector s-sz 0.0))
             (si8-1 (make-u8vector s-sz 0))
             (ssc-1 (make-f32vector sc-sz 0.0))
             (q     (make-f32vector q-sz 0.0))
             (k     (make-f32vector q-sz 0.0))
             (v     (make-f32vector v-sz 0.0))
             (al    (make-f32vector ab-sz 0.92))
             (be    (make-f32vector ab-sz 0.25))
             (o1    (make-f32vector v-sz 0.0))
             (o8    (make-f32vector v-sz 0.0))
             (pool  (create-worker-slab-pool 8))
             (p1    (compile-emmu-gdn-q8-spec-plan nh K dk dv 42 1))
             (p8    (compile-emmu-gdn-q8-spec-plan nh K dk dv 42 8)))
        ;; Populate deterministic non-trivial state and tree tensors
        (let lp ((i 0 :- :fixnum))
          (when (fx< i s-sz)
            (f32vector-set! sf32 i (fl* 0.15 (flsin (fl* (exact->inexact i) 0.013))))
            (lp (fx+ i 1))))
        (let lp ((i 0 :- :fixnum))
          (when (fx< i q-sz)
            (f32vector-set! q i (fl* 0.12 (flcos (fl* (exact->inexact i) 0.017))))
            (f32vector-set! k i (fl* 0.09 (flsin (fl* (exact->inexact i) 0.019))))
            (lp (fx+ i 1))))
        (let lp ((i 0 :- :fixnum))
          (when (fx< i v-sz)
            (f32vector-set! v i (fl* 0.18 (flsin (fl* (exact->inexact i) 0.011))))
            (lp (fx+ i 1))))
        (quantize-emmu-gdn-q8-state! sf32 nh dv dk si8-1 ssc-1)
        (let* ((snap-i8 (%u8-copy si8-1))
               (snap-sc (%f32-copy ssc-1))
               (si8-8   (%u8-copy si8-1))
               (ssc-8   (%f32-copy ssc-1)))
          ;; 1. Verify read-only speculative evaluation (`commit-len = 0`) leaves Q8_0 state 100% untouched
          ;;    and produces 0-ULP bit-identical outputs between 1W and 8W!
          (execute-emmu-gdn-q8-spec-tree-smp! p1 topo si8-1 ssc-1 q k v al be #f 0 42 o1 pool)
          (execute-emmu-gdn-q8-spec-tree-smp! p8 topo si8-8 ssc-8 q k v al be #f 0 42 o8 pool)
          (check (%u8-exact-eq? si8-1 snap-i8) => #t)
          (check (%f32-exact-eq? ssc-1 snap-sc) => #t)
          (check (%f32-exact-eq? o1 o8) => #t)
          ;; 2. Red-Team RT-3: Cross-tenant expected-domain mismatch MUST fail closed
          (check (%raises? (lambda ()
                             (execute-emmu-gdn-q8-spec-tree-smp! p8 topo si8-8 ssc-8 q k v al be #f 0 99 o8 pool))) => #t)
          ;; 3. Red-Team RT-2: Commit accepted path (0 -> 1 -> 3 -> 6, commit-len = 4);
          ;;    poisoning rejected node 7's K/V with +9999.0 MUST NOT affect committed Q8_0 state
          ;;    OR any accepted node output (0-ULP identical)!
          (let* ((path     (u32vector 0 1 3 6))
                 (k-poison (%f32-copy k))
                 (v-poison (%f32-copy v))
                 (si8-p    (%u8-copy snap-i8))
                 (ssc-p    (%f32-copy snap-sc))
                 (o-clean  (make-f32vector v-sz 0.0))
                 (o-poison (make-f32vector v-sz 0.0)))
            ;; Poison rejected leaf node 7 (ancestor_mask = 0->2->4->7, disjoint from 0->1->3->6!)
            (let h-lp ((h 0 :- :fixnum))
              (when (fx< h nh)
                (let ((koff (fx* (fx+ (fx* h K) 7) dk))
                      (voff (fx* (fx+ (fx* h K) 7) dv)))
                  (let d-lp ((d 0 :- :fixnum))
                    (when (fx< d dk)
                      (f32vector-set! k-poison (fx+ koff d) 9999.0)
                      (f32vector-set! v-poison (fx+ voff d) -9999.0)
                      (d-lp (fx+ d 1)))))
                (h-lp (fx+ h 1))))
            (execute-emmu-gdn-q8-spec-tree-smp! p8 topo si8-8 ssc-8 q k        v        al be path 4 42 o-clean  pool)
            (execute-emmu-gdn-q8-spec-tree-smp! p8 topo si8-p ssc-p q k-poison v-poison al be path 4 42 o-poison pool)
            ;; Committed state actually evolved from snapshot AND is 0-ULP immune to rejected branch poison!
            (check (%u8-exact-eq? si8-8 snap-i8) => #f)
            (check (%u8-exact-eq? si8-8 si8-p) => #t)
            (check (%f32-exact-eq? ssc-8 ssc-p) => #t)
            ;; Accepted nodes (0, 1, 3, 6) are 0-ULP immune to rejected node 7 poison!
            (let h-lp ((h 0 :- :fixnum))
              (when (fx< h nh)
                (for-each
                  (lambda (acc-node)
                    (let ((off (fx* (fx+ (fx* h K) acc-node) dv)))
                      (let d-lp ((d 0 :- :fixnum))
                        (when (fx< d dv)
                          (check (fl= (f32vector-ref o-clean (fx+ off d))
                                      (f32vector-ref o-poison (fx+ off d))) => #t)
                          (d-lp (fx+ d 1))))))
                  '(0 1 3 6))
                (h-lp (fx+ h 1))))))))))
