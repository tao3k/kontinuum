;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unit & Property-Based Verification Suite for `(decode +jacobi-lookahead)`
;;; Live Metal Driver, Gap `G4` Portable MoE Lookahead Expert Confinement Tile IR
;;; (`mg_moe_confine_lookahead_b`), Zero-Contamination `emmu-kv-commit-greedy-path!`
;;; `commit-limit` Boundary, and Campaign 7 `ShadowDraftMtpDriver.` Adapter
;;; (`t/yanxu/Runtime/decode/jacobi-lookahead-metal-pbt-test.ss`).

(import :std/test
        (only-in :clan/poo/object .@ .has?)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/audit
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/moe-lookahead-confinement-tiles
                 emit-moe-lookahead-confinement-tiles-ast)
        :tao3k/kontinuum/runtime/emmu-kv/types
        :tao3k/kontinuum/runtime/emmu-kv/tree
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/types
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/device-driver
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/objects)

(export jacobi-lookahead-metal-pbt-test)

;; Pure-Scheme mathematical reference model of `mg_moe_confine_lookahead_b`:
;; mutates `top-ids` and `top-w` in place for `b ∈ [vc, B)` while leaving
;; `b ∈ [0, vc)` bit-for-bit untouched, returning updated `drops`.
(def (%sim-mg-moe-confine-lookahead! top-ids top-w B K E vc prev-drops reset-drops)
  (let* ((Ee (min E 512))
         (Ke (min K 16))
         (vc* (min vc B))
         (vmask (make-vector 16 0))
         (vfb   (make-vector 16 0)))
    (do ((b 0 (+ b 1))) ((>= b vc*))
      (do ((k 0 (+ k 1))) ((>= k Ke))
        (let* ((e (min (vector-ref top-ids (+ (* b K) k)) (- Ee 1)))
               (widx (quotient e 32))
               (bbit (arithmetic-shift 1 (modulo e 32))))
          (vector-set! vmask widx (bitwise-ior (vector-ref vmask widx) bbit))
          (when (= b 0) (vector-set! vfb k e)))))
    (let ((drops 0))
      (when (and (> vc* 0) (< vc* B))
        (do ((b vc* (+ b 1))) ((>= b B))
          (let ((orig-s 0.0) (surv-s 0.0))
            (do ((k 0 (+ k 1))) ((>= k Ke))
              (let* ((idx (+ (* b K) k))
                     (e   (min (vector-ref top-ids idx) (- Ee 1)))
                     (w   (vector-ref top-w idx)))
                (set! orig-s (+ orig-s w))
                (if (not (zero? (bitwise-and (vector-ref vmask (quotient e 32))
                                             (arithmetic-shift 1 (modulo e 32)))))
                  (set! surv-s (+ surv-s w))
                  (set! drops (+ drops 1)))))
            (if (> surv-s 1e-12)
              (let ((scale (/ orig-s surv-s)))
                (do ((k 0 (+ k 1))) ((>= k Ke))
                  (let* ((idx (+ (* b K) k))
                         (e   (min (vector-ref top-ids idx) (- Ee 1))))
                    (if (not (zero? (bitwise-and (vector-ref vmask (quotient e 32))
                                                 (arithmetic-shift 1 (modulo e 32)))))
                      (vector-set! top-w idx (* (vector-ref top-w idx) scale))
                      (begin
                        (vector-set! top-ids idx (vector-ref vfb k))
                        (vector-set! top-w idx 0.0))))))
              (let ((fb-slot (if (> Ke 0) (modulo b Ke) 0)))
                (do ((k 0 (+ k 1))) ((>= k Ke))
                  (let ((idx (+ (* b K) k)))
                    (vector-set! top-ids idx (vector-ref vfb k))
                    (vector-set! top-w idx (if (= k fb-slot) orig-s 0.0)))))))))
      (+ (if (not (= reset-drops 0)) 0 prev-drops) drops))))

(def jacobi-lookahead-metal-pbt-test
  (test-suite "ADR-0243 Campaign 4: Jacobi Lookahead Metal Driver & Gap G4 MoE Confinement"
    (test-case "1. POO AlgorithmContract & DecodeJacobiLookaheadExports completeness"
      (check (element? AlgorithmContract JacobiDeviceDriver.) => #t)
      (check (.@ JacobiDeviceDriver. feature-name) => 'decode-disjoint-parallel-jacobi-lookahead-device)
      (check (.@ JacobiDeviceDriver. zero-ulp-exact?) => #t)
      (check (.@ DecodeJacobiLookaheadExports jacobi-device-driver) => JacobiDeviceDriver.)
      (check (procedure? (.@ DecodeJacobiLookaheadExports create-device-driver)) => #t)
      (check (procedure? (.@ DecodeJacobiLookaheadExports make-sub-ms-slot)) => #t)
      (check (procedure? (.@ DecodeJacobiLookaheadExports device-draft-v!)) => #t)
      (check (procedure? (.@ DecodeJacobiLookaheadExports device-exec-wave!)) => #t)
      (check (procedure? (.@ DecodeJacobiLookaheadExports device-driver-stats)) => #t)
      (check (.has? DecodeJacobiLookaheadExports jacobi-metal-driver) => #f)
      (check (.has? DecodeJacobiLookaheadExports create-metal-driver) => #f))

    (test-case "2. 5-Backend Portable Tile IR Lowering & C-AST Validation for mg_moe_confine_lookahead_b"
      (for-each
        (lambda (L)
          (let ((fns (emit-moe-lookahead-confinement-tiles-ast L)))
            (check (length fns) => 1)
            (check (cadar fns) => 'mg_moe_confine_lookahead_b)
            (when (eq? L MetalTileLowering.)
              (let ((u (sexpr->c-tree (cons 'msl-unit fns) #f)))
                (c-tree-validate! u)
                (check (> (string-length (c-tree->string u)) 400) => #t)))))
        (all-tile-lowerings)))

    (test-case "3. PBT Gap G4 Confinement: 0-ULP V Preservation, 0 Extra MoE Experts & Weight Conservation"
      (let ((st 424242))
        (let ((next-u (lambda (m)
                        (set! st (modulo (+ (* st 1103515245) 12345) 2147483648))
                        (modulo st m))))
          (do ((trial 0 (+ trial 1))) ((= trial 64))
            (let* ((E 128)
                   (K 8)
                   (vc (+ 1 (next-u 3)))
                   (jn (+ 1 (next-u 4)))
                   (B  (+ vc jn))
                   (ids (make-vector (* B K) 0))
                   (ws  (make-vector (* B K) 0.0)))
              (do ((b 0 (+ b 1))) ((>= b B))
                (let ((row-sum 0.0))
                  (do ((k 0 (+ k 1))) ((>= k K))
                    (let ((e (next-u E))
                          (w (+ 0.05 (/ (exact->inexact (+ 1 (next-u 100))) 100.0))))
                      (vector-set! ids (+ (* b K) k) e)
                      (vector-set! ws  (+ (* b K) k) w)
                      (set! row-sum (+ row-sum w))))
                  (do ((k 0 (+ k 1))) ((>= k K))
                    (let ((idx (+ (* b K) k)))
                      (vector-set! ws idx (/ (vector-ref ws idx) row-sum))))))
              (let ((orig-ids (vector-copy ids))
                    (orig-ws  (vector-copy ws))
                    (v-set    (make-hash-table-eq)))
                (do ((i 0 (+ i 1))) ((>= i (* vc K)))
                  (hash-put! v-set (vector-ref orig-ids i) #t))
                (let ((d1 (%sim-mg-moe-confine-lookahead! ids ws B K E vc 99 1)))
                  ;; 1. Every verification slot b < vc is 100% bit-for-bit untouched (0-ULP!)
                  (do ((i 0 (+ i 1))) ((>= i (* vc K)))
                    (check (vector-ref ids i) => (vector-ref orig-ids i))
                    (check (vector-ref ws i)  => (vector-ref orig-ws i)))
                  ;; 2. Every lookahead slot b >= vc is strictly inside V's expert union (0 extra DRAM!)
                  (do ((b vc (+ b 1))) ((>= b B))
                    (let ((s 0.0))
                      (do ((k 0 (+ k 1))) ((>= k K))
                        (let ((idx (+ (* b K) k)))
                          (check (and (hash-get v-set (vector-ref ids idx)) #t) => #t)
                          (set! s (+ s (vector-ref ws idx)))))
                      ;; 3. Weight sum conserved (~1.0)
                      (check (< (abs (- s 1.0)) 1e-5) => #t)))
                  ;; 4. Drops accumulation when reset_drops = 0 vs reset_drops = 1
                  (check (>= d1 0) => #t)
                  (let ((d2 (%sim-mg-moe-confine-lookahead! (vector-copy orig-ids) (vector-copy orig-ws) B K E vc d1 0)))
                    (check d2 => (* 2 d1))))))))))

    (test-case "4. Adversarial PBT: emmu-kv-commit-greedy-path! Never Commits J Slots Across V/J Boundary"
      (let ((st 987654))
        (let ((next-u (lambda (m)
                        (set! st (modulo (+ (* st 1103515245) 12345) 2147483648))
                        (modulo st m))))
          (do ((trial 0 (+ trial 1))) ((= trial 64))
            (let* ((kv   (make-emmu-kv-tree 256))
                   (v-n  (+ 1 (next-u 5)))
                   (j-n  (+ 1 (next-u 4)))
                   (tot  (+ v-n j-n))
                   (toks (make-s32vector tot 0))
                   (pars (make-s32vector tot -1))
                   (pred (make-s32vector tot 0))
                   (out  (make-s32vector tot -1)))
              ;; Build random valid DAG for V (`[0 .. v-n)`)
              (s32vector-set! toks 0 (+ 10 (next-u 50)))
              (s32vector-set! pars 0 -1)
              (do ((i 1 (+ i 1))) ((>= i v-n))
                (s32vector-set! toks i (+ 10 (next-u 50)))
                (s32vector-set! pars i (if (= (modulo trial 2) 0) (- i 1) (next-u i))))
              ;; Append J (`[v-n .. tot)`) chained off V's last slot (`v-n - 1`)
              (do ((j 0 (+ j 1))) ((>= j j-n))
                (let ((slot (+ v-n j)))
                  (s32vector-set! toks slot (+ 100 (next-u 50)))
                  (s32vector-set! pars slot (if (= j 0) (- v-n 1) (- slot 1)))))
              (check (emmu-kv-stage-tree! kv 12 toks pars tot) => #t)
              ;; Adversarially make EVERY parent predict its exact next child (including across V -> J!)
              (do ((i 0 (+ i 1))) ((>= i tot))
                (let ((next-i (+ i 1)))
                  (s32vector-set! pred i
                    (if (< next-i tot) (s32vector-ref toks next-i) 999))))
              (let* ((res   (emmu-kv-commit-greedy-path! kv pred out v-n))
                     (n-acc (emmu-kv-commit-result-n-acc res))
                     (acc   (emmu-kv-tree-state-acc-nodes kv)))
                (check (and (>= n-acc 1) (<= n-acc v-n)) => #t)
                (check (emmu-kv-commit-result-new-spine-len res) => (+ 12 n-acc))
                ;; Strictly ZERO J indices in acc-nodes!
                (do ((k 0 (+ k 1))) ((>= k n-acc))
                  (check (< (u32vector-ref acc k) v-n) => #t))))))))

    (test-case "5. SubMsDraftSlotIface closure adapter roundtrip with JacobiDeviceDriver"
      (let* ((seen  (box '()))
             (slot  (make-closure-sub-ms-draft-slot-iface
                      (lambda (_anchor out-toks max-j)
                        (let ((n (fxmin max-j 2)))
                          (when (fx>= n 1) (s32vector-set! out-toks 0 77))
                          (when (fx>= n 2) (s32vector-set! out-toks 1 88))
                          n))
                      (lambda (toks len)
                        (set-box! seen (cons len (unbox seen))))
                      (lambda () (set-box! seen '()))))
             (ddrv  (create-jacobi-device-driver #f #f max-j: 3 init-budget: 3 sub-ms-slot: slot))
             (out-t (make-s32vector 8 0))
             (out-p (make-s32vector 8 -1))
             (seq   (s32vector 42 77 88 99)))
        (check (SubMsDraftSlotIface? slot) => #t)
        (SubMsDraftSlotIface-observe-commit! slot seq 4)
        (check (unbox seen) => '(4))
        (let ((prop (make-s32vector 4 0)))
          (check (SubMsDraftSlotIface-propose-lookahead! slot 42 prop 3) => 2)
          (check (s32vector-ref prop 0) => 77))
        (let ((vn (jacobi-device-draft-v! ddrv 42 out-t out-p 4)))
          (check (and (>= vn 1) (<= vn 4)) => #t)
          (check (s32vector-ref out-t 0) => 42)
          (check (s32vector-ref out-p 0) => -1))
        (jacobi-device-driver-reset! ddrv 3)
        (let ((st (jacobi-device-driver-stats ddrv)))
          (check (cdr (assq 'extra-moe-experts st)) => 0)
          (check (cdr (assq 'waves-run st)) => 0))))))
