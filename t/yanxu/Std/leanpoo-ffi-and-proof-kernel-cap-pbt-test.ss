;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Multi-Thread SMP Verification for Kontinuum's Native
;;; Zero-Serialization `LeanPoo.FFI` Direct `lean_object*` Handle Binding
;;; (`:tao3k/kontinuum/dev/leanpoo-ffi`) and Tier-1 `FormalProofKernelCap.`.

(import :std/test
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
        :tao3k/kontinuum/dev/leanpoo-ffi)

(export leanpoo-ffi-and-proof-kernel-cap-pbt-test)

(def leanpoo-ffi-and-proof-kernel-cap-pbt-test
  (test-suite "LeanPoo Zero-Serialization C11 Object FFI and FormalProofKernelCap Laws"

    (test-case "Section 1: Persistent lean_object* obligation table handle & 64-bit closePending isomorphism"
      (let ((cap (make-native-leanpoo-proof-kernel-capability))
            ;; Construct persistent `Array UInt64` handle ONCE in Lean heap (`0` serialization!)
            (obl-tbl (leanpoo-make-u64-table '(#b0001 #b0110 #b0100 #b1000))))
        (with-formal-proof-kernel-capability cap
          (lambda ()
            (check (formal-proof-kernel-abi-version) => 1)
            (check (leanpoo-ffi-obl-affected64? #b0110 #b0100) => #t)
            (check (leanpoo-ffi-obl-affected64? #b0110 #b1000) => #f)
            (let ((pend-ttt  (formal-proof-kernel-pending-mask obl-tbl #b1000))
                  (pend-emuu (formal-proof-kernel-pending-mask obl-tbl #b0100)))
              (check pend-ttt => #b1000)
              (check pend-emuu => #b0110)
              (check (formal-proof-kernel-close-pending-mask #b1111 #b1111 pend-ttt #b1000) => #b1111)
              (check (formal-proof-kernel-close-pending-mask #b1111 #b1111 pend-emuu #b0010) => 0)
              (check (formal-proof-kernel-close-pending-mask #b0111 #b1111 0 0) => 0)
              (check (formal-proof-kernel-close-pending-mask #b1111 #b1111 0 0) => #b1111))))))

    (test-case "Section 2: Persistent lean_object* C3/C4 graph handles, cycle refusal, and 128-bit digest"
      (let* ((cap (make-native-leanpoo-proof-kernel-capability))
             (preset-alist
               '(("workload-preset-base")
                 ("interactive-low-latency" "workload-preset-base")
                 ("host-symbiotic-quiet"    "workload-preset-base")
                 ("user-custom-preset"      "interactive-low-latency" "host-symbiotic-quiet")))
             ;; Build persistent `C3.Graph` & `C4.Graph` handles ONCE in Lean heap!
             (c3-h (leanpoo-make-c3-graph preset-alist))
             (c4-h (leanpoo-make-c4-graph c3-h)))
        (with-formal-proof-kernel-capability cap
          (lambda ()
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
              (check (string=? d1 d3) => #f))))))

    (test-case "Section 3: Shared lean_mark_mt persistent handle across 8 concurrent Gambit SMP threads"
      (let* ((shared-c3 (leanpoo-make-c3-graph
                          '(("base") ("fast" "base") ("local" "base") ("emuu" "fast" "local") ("sigma" "emuu"))))
             (shared-tbl (leanpoo-make-u64-table '(#b0001 #b0010 #b0100 #b1000)))
             (n-threads 8)
             (iters 400)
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
                                       (let* ((p (leanpoo-pending-mask64/table shared-tbl #b1000))
                                              (c (leanpoo-ffi-close-pending64 #b1111 #b1111 p #b1000))
                                              (r (leanpoo-c3-linearize/graph shared-c3 "sigma")))
                                         (ilp (fx+ k 1)
                                              (if (and (= p #b1000)
                                                       (= c #b1111)
                                                       (equal? r '(ok "sigma" "emuu" "fast" "local" "base")))
                                                (fx+ ok 1)
                                                ok))))))))
                             acc)))))
             (total-ok (foldl fx+ 0 (map thread-join! workers)))
             (elapsed-ms (* 1000.0 (- (host-clock-now-s) t0))))
        (check total-ok => (fx* n-threads iters))
        (check (< elapsed-ms 200.0) => #t)))))
