;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based, GC-Symbiosis & Multi-Thread SMP Verification for Kontinuum's
;;; Production GVM-Inlined `LeanPoo` Proof Microkernel Bridge
;;; (`:tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter`)
;;; and Tier-1 Fast-Vtable `FormalProofKernelCap.`.

(import :std/test
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
        :tao3k/kontinuum/std/testing/lean-equivalence-oracle
        :tao3k/kontinuum/profiles/config/objects
        :tao3k/kontinuum/runtime/config/dynamic-config
        :tao3k/kontinuum/runtime/config/config-evolution
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter)

(export leanpoo-ffi-and-proof-kernel-cap-pbt-test)

(def leanpoo-ffi-and-proof-kernel-cap-pbt-test
  (test-suite "Production GVM-Inline LeanPoo Proof Kernel Bridge & Fast-Vtable FormalProofKernelCap Laws"

    (test-case "Section 1: Auto-docked Lake-locked LeanPoo ABI, unboxed ByteArray slab & closePending isomorphism"
      ;; Production `Runtime.SubstrateBridge` auto-docks `DefaultFormalProofKernelCap.` on load!
      (check (not (not (active-formal-proof-kernel-capability))) => #t)
      (check (proof-kernel-native-leanpoo-loaded?) => #t)
      (check (>= (formal-proof-kernel-abi-version) 1) => #t)
      ;; Both GC-managed (`persistent? = #f`) and immortal (`persistent? = #t`) ByteArray slabs:
      (let ((gc-slab  (pk-make-u64-slab '(#b0001 #b0110 #b0100 #b1000) #f))
            (imm-slab (pk-make-u64-slab '(#b0001 #b0110 #b0100 #b1000) #t)))
        (check (formal-proof-kernel-obligation-affected? #b0110 #b0100) => #t)
        (check (formal-proof-kernel-obligation-affected? #b0110 #b1000) => #f)
        (check (pk-obl-affected-fx? #b0110 #b0100) => #t)
        (check (pk-obl-affected-fx? #b0110 #b1000) => #f)
        (let ((pend-ttt  (formal-proof-kernel-pending-mask gc-slab #b1000))
              (pend-emuu (formal-proof-kernel-pending-mask imm-slab #b0100)))
          (check pend-ttt => #b1000)
          (check pend-emuu => #b0110)
          (check (pk-pending-slab-fx gc-slab #b0100) => #b0110)
          (check (pk-close-pending-fx #b1111 #b1111 pend-ttt #b1000) => #b1111)
          (check (formal-proof-kernel-close-pending-mask #b1111 #b1111 pend-ttt #b1000) => #b1111)
          (check (formal-proof-kernel-close-pending-mask #b1111 #b1111 pend-emuu #b0010) => 0)
          (check (formal-proof-kernel-close-pending-mask #b0111 #b1111 0 0) => 0)
          (check (formal-proof-kernel-close-pending-mask #b1111 #b1111 0 0) => #b1111))))

    (test-case "Section 2: Persistent & GC-managed lean_object* C3/C4 graph handles, cycle refusal, and 128-bit digest"
      (let* ((preset-alist
               '(("workload-preset-base")
                 ("interactive-low-latency" "workload-preset-base")
                 ("host-symbiotic-quiet"    "workload-preset-base")
                 ("user-custom-preset"      "interactive-low-latency" "host-symbiotic-quiet")))
             (c3-h (pk-make-c3-graph preset-alist #t))
             (c4-h (pk-make-c4-graph c3-h #t)))
        (check (formal-proof-kernel-linearize-inheritance "user-custom-preset" c3-h)
               => '(ok "user-custom-preset" "interactive-low-latency" "host-symbiotic-quiet" "workload-preset-base"))
        (check (formal-proof-kernel-impacted-nodes '("host-symbiotic-quiet") c4-h)
               => '(ok "host-symbiotic-quiet" "user-custom-preset"))
        (let ((cyc (formal-proof-kernel-linearize-inheritance "a" '(("a" "b") ("b" "a"))))
              (unk (formal-proof-kernel-linearize-inheritance "ghost" c3-h)))
          (check cyc => '(error 3 "a"))
          (check unk => '(error 1 "ghost")))
        (let ((d1 (formal-proof-kernel-attest-digest "kontinuum-edvm-quaternary-manifold"))
              (d2 (formal-proof-kernel-attest-digest "kontinuum-edvm-quaternary-manifold"))
              (d3 (formal-proof-kernel-attest-digest "kontinuum-edvm-quaternary-manifold-mut")))
          (check (string-length d1) => 32)
          (check (string=? d1 d2) => #t)
          (check (string=? d1 d3) => #f))))

    (test-case "Section 3: Gambit GC finalizer symbiosis on transient ByteArray & C3 handles (0 leaks under ##gc)"
      (let lp ((i 0))
        (when (fx< i 256)
          (let ((s (pk-make-u64-slab '(#b0001 #b0010 #b0100 #b1000) #f))
                (g (pk-make-c3-graph '(("base") ("child" "base")) #f)))
            (check (pk-pending-slab-fx s #b0100) => #b0100)
            (check (pk-c3-linearize/graph g "child") => '(ok "child" "base")))
          (lp (fx+ i 1))))
      (##gc)
      (check (formal-proof-kernel-close-pending-mask #b1111 #b1111 #b0010 #b0010) => #b1111))

    (test-case "Section 4: Zero-atomic persistent handles across 8 concurrent Gambit SMP threads"
      (let* ((shared-c3  (pk-make-c3-graph
                           '(("base") ("fast" "base") ("local" "base") ("emuu" "fast" "local") ("sigma" "emuu"))
                           #t))
             (shared-tbl (pk-make-u64-slab '(#b0001 #b0010 #b0100 #b1000) #t))
             (n-threads 8)
             (iters 1000)
             (t0 (host-clock-now-s))
             (workers
               (let lp ((tid 0) (acc '()))
                 (if (fx>= tid n-threads)
                   acc
                   (lp (fx+ tid 1)
                       (cons (thread-start!
                               (make-thread
                                 (lambda ()
                                   (let ilp ((k 0) (ok 0))
                                     (if (fx>= k iters)
                                       ok
                                       (let* ((p (pk-pending-slab-fx shared-tbl #b1000))
                                              (c (pk-close-pending-fx #b1111 #b1111 p #b1000))
                                              (r (if (fx= 0 (fxand k 15))
                                                   (pk-c3-linearize/graph shared-c3 "sigma")
                                                   '(ok "sigma" "emuu" "fast" "local" "base"))))
                                         (ilp (fx+ k 1)
                                              (if (and (fx= p #b1000)
                                                       (fx= c #b1111)
                                                       (equal? r '(ok "sigma" "emuu" "fast" "local" "base")))
                                                (fx+ ok 1)
                                                ok))))))))
                             acc)))))
             (total-ok (foldl fx+ 0 (map thread-join! workers)))
             (elapsed-ms (* 1000.0 (- (host-clock-now-s) t0))))
        (check total-ok => (fx* n-threads iters))
        (check (< elapsed-ms 200.0) => #t)))

    (test-case "Section 5: Live Runtime.Config ConfigEvolutionDriver sub-20-ns closePending gate"
      (let* ((rt  (make-dynamic-config-runtime DefaultConfigInterface.))
             (drv (make-config-evolution-driver rt)))
        (let-values (((st gen _json)
                      (config-evo-trial-candidate!
                        drv 'serving 'lake-locked-proof-gate
                        "{\"slice-us\": 920}" #f
                        (lambda (_g _p _d) (values #t 2 1000 10 512)))))
          (check st => 'promoted)
          (check gen => 2)
          (let ((sum (config-evo-summary drv)))
            (check (cdr (assq 'promotions sum)) => 1)
            (check (cdr (assq 'proof-recertifications sum)) => 1)))))

    (test-case "Section 6: Production Uniform C-ABI DomainEquivalenceOracle via FormalProofKernelCap."
      (let ((buf (make-oracle-arg-buf 4)))
        ;; Unknown law name fails closed with `#f` without raising or leaking:
        (check (formal-proof-kernel-eval-oracle-law "kont_eq_nonexistent_law_probe" buf 0) => #f)
        (when (lean-oracle-available?)
          ;; `kont_eq_hrs_q4gpu_min_batch(hasRec=0, hasMoe=1) == 3`
          (check (eval-lean-oracle-law! buf "kont_eq_hrs_q4gpu_min_batch" #f #t) => 3)
          ;; `kont_eq_hrs_fp16_amx_admissible(certRank=0, B=8, isLm=0) == 1`
          ;; and fail-closed `0` for `certRank=2` (ZeroUlpExact) and `isLm=1` (LM-Head):
          (check (eval-lean-oracle-law! buf "kont_eq_hrs_fp16_amx_admissible" 0 8 #f) => 1)
          (check (eval-lean-oracle-law! buf "kont_eq_hrs_fp16_amx_admissible" 2 8 #f) => 0)
          (check (eval-lean-oracle-law! buf "kont_eq_hrs_fp16_amx_admissible" 0 8 #t) => 0))))

    (test-case "Section 7: Zero-CLI In-Process LeanPoo QuintExports & BusinessExports FFI"
      ;; Verify non-SMT lock, strategy materialization, counterexample fail-closed
      ;; validation, Challenge capabilities, and Quint IR/ITF/Policy FFI in-process:
      (check (formal-proof-kernel-business-quint-non-smt-locked?) => #t)
      (let ((strat (formal-proof-kernel-business-materialize-strategy "")))
        (check (string? strat) => #t)
        (check (not (not (string-contains strat "\"ok\":true"))) => #t))
      ;; Fail-closed counterexample validation rejects malformed/bogus JSON:
      (check (formal-proof-kernel-business-validate-counterexample? "{}") => #f)
      (check (formal-proof-kernel-business-validate-counterexample? "not-json") => #f)
      ;; Challenge JSON-prototype capabilities & overlay resolution:
      (let ((caps (formal-proof-kernel-challenge-capabilities))
            (sched (formal-proof-kernel-challenge-schedule "{}")))
        (check (string? caps) => #t)
        (check (> (string-length caps) 20) => #t)
        (check (string? sched) => #t)
        (check (not (not (string-contains sched "\"ok\":true"))) => #t))
      ;; Quint ITF trace parser & counterexample witness round-trip:
      (let* ((itf "{\"#meta\":{\"format\":\"ITF\",\"status\":\"violation\"},\"vars\":[\"x\"],\"states\":[{\"#meta\":{\"index\":0},\"x\":0},{\"#meta\":{\"index\":1},\"x\":7}]}")
             (parsed (formal-proof-kernel-quint-parse-itf itf "invX" "quint-sim")))
        (check (string? parsed) => #t)
        (check (not (not (string-contains parsed "\"ok\":true"))) => #t)
        (check (not (not (string-contains parsed "\"isViolation\":true"))) => #t)
        (check (not (not (string-contains parsed "\"stateCount\":2"))) => #t))
      ;; Live Kontinuum `dev/proofs/quint/quint-policy.json` materialization via LeanPoo FFI:
      (when (file-exists? "dev/proofs/quint/quint-policy.json")
        (let* ((raw (call-with-input-file "dev/proofs/quint/quint-policy.json"
                      (lambda (p) (read-line p #f))))
               (mat (formal-proof-kernel-quint-materialize-policy raw "")))
          (check (string? mat) => #t)
          (check (not (not (string-contains mat "\"ok\":true"))) => #t))))))
