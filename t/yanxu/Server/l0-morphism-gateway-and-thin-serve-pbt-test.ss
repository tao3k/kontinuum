;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT Suite for `(http-plane +l0-morphism-gateway)` Dual-Epoch Fenced `L0`
;;; Short-Circuit (`0` GPU wave dispatches, `< 5 us` warm hit) and Converged
;;; Thin `Server.HttpPlane` Entrypoint (`kontinuum-serve.ss`).

(import :std/test
        (only-in :clan/poo/object .@ object?)
        (prefix-in :tao3k/kontinuum/server/http-plane/interface hp.)
        (prefix-in :tao3k/kontinuum/server/http-plane/features/l0-morphism-gateway/interface l0gw.)
        (prefix-in :tao3k/kontinuum/server/http-plane/kontinuum-serve srv.))

(export l0-morphism-gateway-and-thin-serve-pbt-test)

(def l0-morphism-gateway-and-thin-serve-pbt-test
  (test-suite "HttpPlane +l0-morphism-gateway Dual-Epoch TLB & Thin Serve Entrypoint"

    (test-case "1. HttpPlane declarative feature assembly mounts +l0-morphism-gateway cleanly"
      (check (hp.http-plane-admissible?) => #t)
      (check (hp.http-plane-feature-enabled? 'l0-morphism-gateway) => #t)
      (check (object? (.@ hp.HttpPlaneWithFeatures. l0-morphism-gateway)) => #t)
      (check (procedure? srv.main) => #t)
      (check (fixnum? (srv.serve-shutdown-fault-count)) => #t)
      (check (fixnum? (srv.kontinuum-serve-fault-count)) => #t))

    (test-case "2. Certified L0 distill -> warm TLB hit with 0 GPU dispatches & < 5 us latency"
      (let* ((gw  (l0gw.create-l0-morphism-gateway))
             (req (hash ("messages"
                         (list (hash ("role" "user")
                                     ("content" "Find the remainder when 7^100 is divided by 13."))))
                        ("temperature" 0.0)
                        ("n" 1))))
        ;; First call: fresh zero-residual distill & TLB interning (0 GPU wakes!)
        (let-values (((hit1? ans1 mk1 cache1? _ns1) (l0gw.l0-morphism-gateway-try-resolve! gw req)))
          (check hit1? => #t)
          (check cache1? => #f)
          (check mk1 => 'modular-exponentiation)
          (check ans1 => "FINAL_ANSWER: 9"))
        ;; Second call: direct O(1) FNV64 TLB hit with 0 GPU dispatches and < 5 us latency!
        (let ((min-ns 1000000000))
          (do ((i 0 (fx+ i 1))) ((fx>= i 16))
            (let-values (((hit2? ans2 mk2 cache2? ns2) (l0gw.l0-morphism-gateway-try-resolve! gw req)))
              (check hit2? => #t)
              (check cache2? => #t)
              (check mk2 => 'modular-exponentiation)
              (check ans2 => "FINAL_ANSWER: 9")
              (when (fx< ns2 min-ns) (set! min-ns ns2))))
          (check (fx< min-ns 5000) => #t)
          (let ((st (l0gw.l0-morphism-gateway-stats gw)))
            (check (cdr (assq 'gpu-wave-dispatches st)) => 0)
            (check (cdr (assq 'l0-cache-hits st)) => 16)))))

    (test-case "3. Dual-epoch fences (DRed & SI-Plasticity) immediately evict stale L0 entries fail-closed"
      (let* ((gw  (l0gw.create-l0-morphism-gateway))
             (req (hash ("prompt" "How many 3-element subsets does a set of 10 elements have?")
                        ("temperature" 0.0)
                        ("n" 1))))
        ;; Intern entry at (dred=1, plast=1)
        (let-values (((h1? a1 _m1 _c1? _n1) (l0gw.l0-morphism-gateway-try-resolve! gw req)))
          (check h1? => #t)
          (check a1 => "FINAL_ANSWER: 120"))
        ;; Bump SI-Plasticity epoch (1 -> 2): cached lookup MUST fail closed!
        (check (l0gw.l0-morphism-gateway-bump-plasticity-epoch! gw) => 2)
        (let-values (((h2? _a2 _m2 _c2? _n2)
                      (l0gw.l0-morphism-gateway-try-resolve! gw req allow-fresh-distill?: #f)))
          (check h2? => #f))
        ;; Re-intern at (dred=1, plast=2), then bump DRed epoch (1 -> 2): MUST fail closed!
        (let-values (((h3? _a3 _m3 _c3? _n3) (l0gw.l0-morphism-gateway-try-resolve! gw req)))
          (check h3? => #t))
        (check (l0gw.l0-morphism-gateway-retract-dred-epoch! gw) => 2)
        (let-values (((h4? _a4 _m4 _c4? _n4)
                      (l0gw.l0-morphism-gateway-try-resolve! gw req allow-fresh-distill?: #f)))
          (check h4? => #f))
        (check (cdr (assq 'epoch-fenced (l0gw.l0-morphism-gateway-stats gw))) => 2)))

    (test-case "4. Non-deterministic or constrained requests fail closed away from L0 TLB"
      (let ((gw (l0gw.create-l0-morphism-gateway)))
        (let-values (((h-temp? _a _m _c _n)
                      (l0gw.l0-morphism-gateway-try-resolve!
                        gw (hash ("prompt" "Find the remainder when 7^100 is divided by 13.")
                                 ("temperature" 0.7)))))
          (check h-temp? => #f))
        (let-values (((h-stop? _a _m _c _n)
                      (l0gw.l0-morphism-gateway-try-resolve!
                        gw (hash ("prompt" "Find the remainder when 7^100 is divided by 13.")
                                 ("stop" (list "\n"))))))
          (check h-stop? => #f))
        (let-values (((h-off? _a _m _c _n)
                      (l0gw.l0-morphism-gateway-try-resolve!
                        gw (hash ("prompt" "Find the remainder when 7^100 is divided by 13.")
                                 ("epistemic_short_circuit" #f)))))
          (check h-off? => #f))))))
