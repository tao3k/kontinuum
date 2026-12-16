;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF Conformance & Declarative Attack Replay Oracle for
;;; Target #53 (`serving-acceleration-convergence`).

(import (only-in :std/encoding/json/util read-json json->alist)
        :std/misc/ports
        :tao3k/kontinuum/std/algorithms/serving-acceleration-policy
        :tao3k/kontinuum/runtime/decode/trace-jit-wave-bridge)

(include "itf-harness.ss")

(def (jbool x) (eq? x #t))

(def (%read-json-file path)
  (call-with-input-file path read-json))

(def (%assert-eq! ctx got want)
  (unless (equal? got want)
    (error (string-append "CONFORMANCE-MISMATCH: " ctx) got want)))

(def (%verify-step! step-idx st)
  (let* ((a-slot   (jint (jref st "activeSlot")))
         (a-vocab  (jint (jref st "activeVocab")))
         (has-moe? (jbool (jref st "activeHasMoe")))
         (arena?   (jbool (jref st "arenaAttached")))
         (pvm?     (jbool (jref st "pvmAttached")))
         (packs    (jint (jref st "arenaPackCount")))
         (turns    (jint (jref st "activeTurns")))
         (avail    (jint (jref st "availRamMb")))
         (est      (jint (jref st "estPackMb")))
         (floor-mb (jint (jref st "floorRamMb")))
         (j-slot   (jint (jref st "jitSlot")))
         (j-vocab  (jint (jref st "jitVocab")))
         (mask     (jint (jref st "lastTierMask")))
         (c-leak   (jint (jref st "crossModelLeakCount")))
         (s-fault  (jint (jref st "stochasticJitFaultCount")))
         (g-ovf    (jint (jref st "graftOverflowCount")))
         (t-fault  (jint (jref st "activeTurnPackFaultCount")))
         (m-fault  (jint (jref st "moePackFaultCount"))))
    (%assert-eq! (string-append "step " (number->string step-idx) " jit-scope")
                 (trace-jit-slot-scope-valid? j-slot a-slot j-vocab a-vocab) #t)
    (%assert-eq! (string-append "step " (number->string step-idx) " tier-mask")
                 (serving-acceleration-tier-mask #t #t arena? pvm? #t) mask)
    (%assert-eq! "no-double-pack" (<= packs 1) #t)
    (%assert-eq! "no-moe-pack"
                 (and (or (not has-moe?) (and (not arena?) (not pvm?))) (= m-fault 0)) #t)
    (%assert-eq! "no-active-turn-pack" (= t-fault 0) #t)
    (%assert-eq! "no-cross-model-leak" (= c-leak 0) #t)
    (%assert-eq! "no-stoch-jit-fault" (= s-fault 0) #t)
    (%assert-eq! "no-graft-overflow" (= g-ovf 0) #t)
    (let ((can-up? (deferred-arena-upgrade-admissible?
                     has-moe? arena? #t turns avail est floor-mb)))
      (when can-up?
        (%assert-eq! "upgrade implies dense quiescent headroom"
                     (and (not has-moe?) (not arena?) (= turns 0) (> est 0)
                          (>= avail (+ est floor-mb)))
                     #t))
      (when (or has-moe? arena? (> turns 0) (<= est 0) (< avail (+ est floor-mb)))
        (%assert-eq! "blocked upgrade" can-up? #f)))))

(def (%run-mutation-killing-checks!)
  (%assert-eq! "upgrade-exact-boundary"
               (deferred-arena-upgrade-admissible? #f #f #t 0 10592 2400 8192) #t)
  (%assert-eq! "upgrade-below-boundary-by-1"
               (deferred-arena-upgrade-admissible? #f #f #t 0 10591 2400 8192) #f)
  (%assert-eq! "upgrade-allow-sync-false"
               (deferred-arena-upgrade-admissible? #f #f #f 0 14000 2400 8192) #f)
  (%assert-eq! "upgrade-zero-est"
               (deferred-arena-upgrade-admissible? #f #f #t 0 14000 0 8192) #f)
  (%assert-eq! "upgrade-active-turns-1"
               (deferred-arena-upgrade-admissible? #f #f #t 1 14000 2400 8192) #f)
  (%assert-eq! "upgrade-moe-blocked"
               (deferred-arena-upgrade-admissible? #t #f #t 0 14000 2400 8192) #f)
  (%assert-eq! "upgrade-already-attached"
               (deferred-arena-upgrade-admissible? #f #t #t 0 14000 2400 8192) #f)
  (%assert-eq! "jit-scope-zero-slot"
               (trace-jit-slot-scope-valid? 0 0 262144 262144) #f)
  (%assert-eq! "jit-scope-zero-vocab"
               (trace-jit-slot-scope-valid? 1 1 0 0) #f)
  (%assert-eq! "jit-scope-slot-mismatch"
               (trace-jit-slot-scope-valid? 1 2 262144 262144) #f)
  (%assert-eq! "jit-scope-vocab-mismatch"
               (trace-jit-slot-scope-valid? 1 1 262144 248320) #f)
  (%assert-eq! "jit-scope-valid"
               (trace-jit-slot-scope-valid? 2 2 248320 248320) #t)
  (%assert-eq! "graft-stoch-0"      (trace-jit-graft-budget #t #t 15 1 8 12) 0)
  (%assert-eq! "graft-nonloss-0"    (trace-jit-graft-budget #f #f 15 1 8 12) 0)
  (%assert-eq! "graft-zero-capG"    (trace-jit-graft-budget #t #f 0 1 8 12) 0)
  (%assert-eq! "graft-zero-macro"   (trace-jit-graft-budget #t #f 15 1 8 0) 0)
  (%assert-eq! "graft-full-tree"    (trace-jit-graft-budget #t #f 15 8 8 12) 0)
  (%assert-eq! "graft-clamped-rem"  (trace-jit-graft-budget #t #f 15 6 8 12) 2)
  (%assert-eq! "graft-clamped-capG" (trace-jit-graft-budget #t #f 3 1 8 12) 3)
  (%assert-eq! "graft-clamped-mac"  (trace-jit-graft-budget #t #f 15 1 8 5) 5)
  (%assert-eq! "obs-ok-min"         (trace-jit-observe-admissible? 4 4 48 #f) #t)
  (%assert-eq! "obs-ok-max"         (trace-jit-observe-admissible? 48 4 48 #f) #t)
  (%assert-eq! "obs-too-short"      (trace-jit-observe-admissible? 3 4 48 #f) #f)
  (%assert-eq! "obs-too-long"       (trace-jit-observe-admissible? 49 4 48 #f) #f)
  (%assert-eq! "obs-stoch-reject"   (trace-jit-observe-admissible? 8 4 48 #t) #f)
  (%assert-eq! "tier-mask-all-false" (serving-acceleration-tier-mask #f #f #f #f #f) 0)
  (%assert-eq! "tier-mask-ssf"       (serving-acceleration-tier-mask #t #f #f #f #f) 1)
  (%assert-eq! "tier-mask-mimo"      (serving-acceleration-tier-mask #f #t #f #f #f) 2)
  (%assert-eq! "tier-mask-q4"        (serving-acceleration-tier-mask #f #f #t #f #f) 4)
  (%assert-eq! "tier-mask-pvm"       (serving-acceleration-tier-mask #f #f #f #t #f) 8)
  (%assert-eq! "tier-mask-jit"       (serving-acceleration-tier-mask #f #f #f #f #t) 16)
  (%assert-eq! "tier-mask-full"      (serving-acceleration-tier-mask #t #t #t #t #t) 31)
  (%assert-eq! "prefetch-zero-file"   (weight-prefetch-stride-offsets 0 4096 4) '())
  (%assert-eq! "prefetch-zero-budget" (weight-prefetch-stride-offsets 15500 0 4) '())
  (%assert-eq! "prefetch-zero-chunk"  (weight-prefetch-stride-offsets 15500 4096 0) '())
  (%assert-eq! "prefetch-tiny-file"   (weight-prefetch-stride-offsets 2 4096 4) '(0))
  (%assert-eq! "prefetch-single-chunk" (weight-prefetch-stride-offsets 100 4 4) '(0))
  (let ((offs (weight-prefetch-stride-offsets 15500 16 4)))
    (%assert-eq! "prefetch-4chunks-len" (length offs) 4)
    (%assert-eq! "prefetch-4chunks-head" (car offs) 0)
    (%assert-eq! "prefetch-4chunks-tail" (car (reverse offs)) 15496)
    (let lp ((xs offs) (prev -1))
      (when (pair? xs)
        (let ((cur (car xs)))
          (unless (and (> cur prev) (<= (+ cur 4) 15500))
            (error "CONFORMANCE-MISMATCH: stride offset invariant violated" cur prev))
          (lp (cdr xs) cur))))
    (%assert-eq! "lw-floor-decoupled" (lightweight-accel-floor-ram-mb 8192) 2048)
    (%assert-eq! "lw-floor-small"     (lightweight-accel-floor-ram-mb 1024) 1024)
    (%assert-eq! "lw-floor-zero"      (lightweight-accel-floor-ram-mb 0) 0)
    (%assert-eq! "corouter-ok"        (natural-fork-corouter-admissible? #t #t #f #t 8) #t)
    (%assert-eq! "corouter-dense"     (natural-fork-corouter-admissible? #f #t #f #t 8) #f)
    (%assert-eq! "corouter-stoch"     (natural-fork-corouter-admissible? #t #t #t #t 8) #f)
    (%assert-eq! "corouter-unclr"     (natural-fork-corouter-admissible? #t #t #f #f 8) #f)
    (%assert-eq! "corouter-low-k"     (natural-fork-corouter-admissible? #t #t #f #t 2) #f)
    (%assert-eq! "corouter-hi-k"      (natural-fork-corouter-admissible? #t #t #f #t 17) #f)
    (let-values (((n1 l1 a1) (natural-fork-stream-cursor-step 0 3 #f))
                 ((n2 l2 a2) (natural-fork-stream-cursor-step 0 3 #t))
                 ((n3 l3 a3) (natural-fork-stream-cursor-step 3 3 #t)))
      (%assert-eq! "cursor-live" (list n1 l1 a1) '(0 #t #f))
      (%assert-eq! "cursor-adv"  (list n2 l2 a2) '(1 #f #t))
      (%assert-eq! "cursor-sat"  (list n3 l3 a3) '(3 #f #f)))
    (%assert-eq! "lanes-desc-stable"
                 (map car (natural-fork-order-lanes-by-stem-desc '((a . 3) (b . 7) (c . 5) (d . 7)) cdr))
                 '(b d c a))
    (%assert-eq! "stratum-anchors-l25"
                 (natural-fork-stratum-anchor-blocks '(64 256 900) 300 420 16)
                 '(0 2 8 9 13))
    (%assert-eq! "stratum-anchors-cap"
                 (natural-fork-stratum-anchor-blocks '(32 64 96 128 160) 192 256 4)
                 '(0 5 6 7))
    (%assert-eq! "stratum-anchors-fail-closed"
                 (natural-fork-stratum-anchor-blocks '(32) 0 0 16)
                 '()))
  ;; Law 54.02 StreamingNaturalFork admission & bounded per-hole token budget checks
  (%assert-eq! "nfork-admit-ok"       (natural-fork-turn-admissible? #f #f #f 1 64 0 65) #t)
  (%assert-eq! "nfork-reject-stoch"   (natural-fork-turn-admissible? #t #f #f 1 64 0 128) #f)
  (%assert-eq! "nfork-reject-think"   (natural-fork-turn-admissible? #f #t #f 1 64 0 128) #f)
  (%assert-eq! "nfork-reject-b1"      (natural-fork-turn-admissible? #f #f #t 1 64 0 128) #f)
  (%assert-eq! "nfork-reject-zero-p"  (natural-fork-turn-admissible? #f #f #f 0 64 0 128) #f)
  (%assert-eq! "nfork-reject-low-mt"  (natural-fork-turn-admissible? #f #f #f 1 63 0 128) #f)
  (%assert-eq! "nfork-reject-neg-kv"  (natural-fork-turn-admissible? #f #f #f 1 64 -1 128) #f)
  (%assert-eq! "nfork-reject-kv-full" (natural-fork-turn-admissible? #f #f #f 1 64 64 128) #f)
  (%assert-eq! "nhole-zero-rem"       (natural-fork-hole-token-budget 0 2 200) 0)
  (%assert-eq! "nhole-low-lanes"      (natural-fork-hole-token-budget 100 1 200) 0)
  (%assert-eq! "nhole-zero-kv"        (natural-fork-hole-token-budget 100 2 0) 0)
  (%assert-eq! "nhole-below-min-16"   (natural-fork-hole-token-budget 30 2 200) 0)
  (%assert-eq! "nhole-exact-min-16"   (natural-fork-hole-token-budget 32 2 200) 16)
  (%assert-eq! "nhole-kv-bound"       (natural-fork-hole-token-budget 200 2 100) 26)
  (%assert-eq! "nhole-cap-64"         (natural-fork-hole-token-budget 500 2 500) 64))

(def (%verify-itf-file! path)
  (let* ((doc    (%read-json-file path))
         (states (jlist (jref doc "states"))))
    (when (null? states)
      (error "CONFORMANCE-MISMATCH: empty ITF trace" path))
    (let lp ((xs states) (idx 0))
      (when (pair? xs)
        (%verify-step! idx (car xs))
        (lp (cdr xs) (+ idx 1))))
    (%run-mutation-killing-checks!)))

(def (%replay-attack! trace-path)
  (let* ((doc   (%read-json-file trace-path))
         (name  (or (jref doc "name") "unknown"))
         (steps (jlist (jref doc "steps")))
         (rejected? #f))
    (for-each
      (lambda (step)
        (let ((op (or (jref step "op") "")))
          (cond
            ((string=? op "check-jit-scope")
             (let* ((got (trace-jit-slot-scope-valid?
                           (jint (jref step "jitSlot"))
                           (jint (jref step "activeSlot"))
                           (jint (jref step "jitVocab"))
                           (jint (jref step "activeVocab"))))
                    (want (jbool (jref step "expectValid"))))
               (unless (eq? got want)
                 (error "ATTACK-BYPASS: jit-scope mismatch" name got want))
               (when (not got) (set! rejected? #t))))
            ((string=? op "check-deferred-upgrade")
             (let* ((got (deferred-arena-upgrade-admissible?
                           (jbool (jref step "hasMoe"))
                           (jbool (jref step "arenaAttached"))
                           (jbool (jref step "allowSyncPack"))
                           (jint (jref step "activeTurns"))
                           (jint (jref step "availRamMb"))
                           (jint (jref step "estPackMb"))
                           (jint (jref step "floorRamMb"))))
                    (want (jbool (jref step "expectUpgrade"))))
               (unless (eq? got want)
                 (error "ATTACK-BYPASS: deferred-upgrade mismatch" name got want))
               (when (or (not got) (string=? name "deferred-dense-arena-stuck-unupgraded"))
                 (set! rejected? #t))))
            ((string=? op "check-jit-graft")
             (let* ((got (trace-jit-graft-budget
                           (jbool (jref step "lossless"))
                           (jbool (jref step "stoch"))
                           (jint (jref step "capG"))
                           (jint (jref step "curTreeN"))
                           (jint (jref step "graftCap"))
                           (jint (jref step "macroLen"))))
                    (want (jint (jref step "expectBudget"))))
               (unless (= got want)
                 (error "ATTACK-BYPASS: jit-graft mismatch" name got want))
               (when (or (= got 0) (< got (jint (jref step "macroLen"))))
                 (set! rejected? #t))))
            ((string=? op "check-jit-observe")
             (let* ((got (trace-jit-observe-admissible?
                           (jint (jref step "verifiedLen"))
                           (jint (jref step "minMacro"))
                           (jint (jref step "maxMacro"))
                           (jbool (jref step "stoch"))))
                    (want (jbool (jref step "expectAdmit"))))
               (unless (eq? got want)
                 (error "ATTACK-BYPASS: jit-observe mismatch" name got want))
               (when (not got) (set! rejected? #t))))
            ((string=? op "check-prefetch-stride")
             (let* ((fmb (jint (jref step "fileMb")))
                    (bmb (jint (jref step "budgetMb")))
                    (cmb (jint (jref step "chunkMb")))
                    (offs (weight-prefetch-stride-offsets fmb bmb cmb)))
               (when (and (jbool (jref step "expectNonEmpty")) (null? offs))
                 (error "DEFENSIVE-FAIL: empty prefetch offsets" name))
               (when (and (jbool (jref step "expectCoversTail"))
                          (not (= (car (reverse offs)) (- fmb cmb))))
                 (error "DEFENSIVE-FAIL: tail not covered" name offs))))
            ((string=? op "trace-jit-roundtrip")
             (let* ((anchor (map jint (jlist (jref step "anchor"))))
                    (span   (map jint (jlist (jref step "span"))))
                    (bridge (create-trace-jit-wave-bridge
                              model-fingerprint: #x4B4F4E5400530001
                              anchor-window: 6
                              lo-anchor-window: 4
                              promote-hits: 2
                              learn-span-len: (length span)))
                    (out-v  (make-s32vector (length span) 0)))
               (do ((i 0 (+ i 1)) (xs span (cdr xs))) ((null? xs))
                 (s32vector-set! out-v i (car xs)))
               (for-each
                 (lambda (_turn)
                   (trace-jit-bridge-reset-context! bridge)
                   (trace-jit-bridge-seed-tokens! bridge anchor)
                   (trace-jit-bridge-observe-committed! bridge (car (reverse anchor)) out-v (length span) #f #f))
                 '(1 2))
               (trace-jit-bridge-reset-context! bridge)
               (trace-jit-bridge-seed-tokens! bridge (append '(999 888 777) anchor))
               (let-values (((wlen draft tier _mlen)
                             (trace-jit-bridge-peek-chain! bridge (car (reverse anchor)) 16 #f #f #f 16)))
                 (let ((hit? (and (u32vector? draft) (> wlen 1) (eq? tier 'hi6))))
                   (unless (eq? hit? (jbool (jref step "expectPromotedHit")))
                     (error "DEFENSIVE-FAIL: TraceJitWaveBridge promotion/hit failed"
                            wlen tier))))))
            (else (error "UNKNOWN-ATTACK-OP" op)))))
      steps)
    (if rejected?
      (begin
        (displayln "[ATTACK-REJECTED] " name)
        (exit 1))
      (begin
        (displayln "[DEFENSIVE-ACCEPTED] " name)
        (exit 0)))))

(def (main . args)
  (cond
    ((and (pair? args) (string=? (car args) "--replay-attack") (pair? (cdr args)))
     (%replay-attack! (cadr args)))
    ((pair? args)
     (for-each %verify-itf-file! args)
     (displayln "[ITF-CONFORMANCE-OK] serving-acceleration-convergence files=" (length args)))
    (else
     (error "usage: serving-acceleration-convergence-itf-conformance.ss [--replay-attack <json> | <itf.json> ...]"))))
