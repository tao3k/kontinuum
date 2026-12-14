;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Adversarial Red-Team Tests for:
;;;   1. Trigger B Zero-Re-Prefill Live Root KV/GDN Reuse Gate (`Lean Theorem 47` + `[RED-NEG 45]`)
;;;   2. Opt-In `Canonical-Quotient-0-ULP` x Non-Prefix `Trace-JIT Cascade` Live Fusion
;;;      & Mode-Isolated `< 256 B` Byzantine Gossip (`Lean Theorem 48` + `[RED-NEG 46..47]`)

(import :std/test
        (only-in :clan/poo/object .def .@)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defmethod)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/runtime/decode/mimo-wave-coalescer
        :tao3k/kontinuum/runtime/decode/canonical-quotient-verifier
        :tao3k/kontinuum/runtime/decode/epistemic-trace-jit
        :tao3k/kontinuum/runtime/decode/trace-jit-wave-bridge)

(export live-fork-reuse-and-quotient-trace-pbt-test)

(def (%make-synthetic-prose-quotient-session)
  (let ((vocab '#("." " but" " However" " the" " The" " system" " uses" " utilizes"
                  " fast" " rapid" " cache" " memory" " avoids" " redundant"
                  " reads" " every" " wave" " cleanly" " now" " today")))
    (make-bpe-quotient-session
      (vector-length vocab)
      (lambda (tid)
        (if (and (fx>= tid 0) (fx< tid (vector-length vocab)))
          (vector-ref vocab tid)
          ""))
      policy: 'prose-lexical)))

(def (%harvest-session! br prefix span)
  (trace-jit-bridge-reset-context! br)
  (trace-jit-bridge-seed-tokens! br prefix #t)
  (let* ((plen (length prefix))
         (cur  (list-ref prefix (fx- plen 1)))
         (slen (length span))
         (v    (make-s32vector slen 0)))
    (let lp ((xs span) (i 0))
      (when (pair? xs)
        (s32vector-set! v i (car xs))
        (lp (cdr xs) (fx+ i 1))))
    (trace-jit-bridge-observe-committed! br cur v slen #f)))

(def live-fork-reuse-and-quotient-trace-pbt-test
  (test-suite "Live Root KV/GDN Reuse & Quotient-Normalized Trace-JIT Cascade"

    (test-case "Theorem 47 & [RED-NEG 45]: Fail-closed live root KV/GDN reuse gate"
      (let ((gate (.@ MimoWaveCoalescer. live-root-reuse-admissible?)))
        ;; Valid banked-GDN (`K=4`, `P=88`, `max-need=64`, `min-cap=1024`) -> ADMIT
        (check (gate 88 88 #f #t 4 64 1024 gdn-banked?: #t) => #t)
        ;; Valid non-recurrent MoE (`K=16`, `P=96`, `max-need=56`, `min-cap=1024`) -> ADMIT
        (check (gate 96 96 #f #f 16 56 1024 gdn-banked?: #f) => #t)
        ;; [RED-NEG 45a]: Stale/divergent GPU position (`gpu-pos != expected-pos`) -> REJECT
        (check (gate 87 88 #f #t 4 64 1024 gdn-banked?: #t) => #f)
        (check (gate 89 88 #f #t 4 64 1024 gdn-banked?: #t) => #f)
        ;; [RED-NEG 45b]: Un-flushed pending R1/CEGAR state (`pending-dirty? = #t`) -> REJECT
        (check (gate 88 88 #t #t 4 64 1024 gdn-banked?: #t) => #f)
        ;; [RED-NEG 45c]: Zero expected pos -> REJECT
        (check (gate 0 0 #f #t 4 64 1024 gdn-banked?: #t) => #f)
        ;; [RED-NEG 45d]: SWA ring wrap overflow (`224 + 8 * 128 = 1248 > 1024`) -> REJECT
        (check (gate 224 224 #f #t 8 128 1024 gdn-banked?: #t) => #f)
        ;; [RED-NEG 45e]: Unbanked recurrent (`gdn-banked?: #f`) -> REJECT
        (check (gate 88 88 #f #t 4 64 1024 gdn-banked?: #f) => #f)))

    (test-case "Theorem 48a: POO/CLOS-MOP quotient-normalized anchor dominance & idempotence"
      (let* ((qs   (%make-synthetic-prose-quotient-session))
             (caps (engine-capabilities TraceJitCascadePolicy.))
             ;; Anchor A uses lexical variants: (" However"=2, " The"=4, " system"=5, " utilizes"=7, " rapid"=9, " cache"=10)
             ;; Anchor B uses canonical equivalents: (" but"=1, " the"=3, " system"=5, " uses"=6, " fast"=8, " cache"=10)
             ;; Span contains non-canonical tokens (" rapid"=9, " utilizes"=7, " The"=4) mixed with canonical tokens!
             (anc-a '(2 4 5 7 9 10))
             (anc-b '(1 3 5 6 8 10))
             (span  '(11 12 13 14 9 7 4 15 16 17 18 19))
             (out-t (make-s32vector 16 0))
             (out-p (make-s32vector 16 -1)))
        (check (quotient-verify-table-idempotent? qs) => #t)
        (check (not (fx= (quotient-normalize-token qs 2) 2)) => #t) ;; " However" -> " but" (1)
        (check (fx= (quotient-normalize-token qs 2) (quotient-normalize-token qs 1)) => #t)
        (check (and (memq 'quotient-normalized-anchor-cascade caps) #t) => #t)
        (check (and (memq 'mode-isolated-byzantine-gossip caps) #t) => #t)
        (check (trace-jit-canonical-mode? TraceJitCascadePolicy. #f) => #f)
        (check (trace-jit-canonical-mode? TraceJitCascadePolicy. qs) => #t)

        ;; 1. Default strict-bit-zero-ulp bridge: raw anchor B MISSES after harvesting raw anchor A!
        (let ((br-raw (create-trace-jit-wave-bridge
                        model-fingerprint: #x11223344556677
                        anchor-window: 6 lo-anchor-window: 4
                        promote-hits: 2 learn-span-len: 12)))
          (%harvest-session! br-raw anc-a span)
          (%harvest-session! br-raw anc-a span)
          (trace-jit-bridge-reset-context! br-raw)
          (trace-jit-bridge-seed-tokens! br-raw anc-b #t)
          (let-values (((n hit?) (trace-jit-bridge-propose-chain! br-raw 10 out-t out-p 16 #f #f #f)))
            (check hit? => #f)
            (check n => 1)))

        ;; 2. Opt-in canonical-quotient-zero-ulp bridge: anchor B HITS anchor A's normalized cartridge
        ;;    AND every drafted token satisfies `N(y_d) == y_d` (0 state-transcript schizophrenia)!
        (let ((br-q (create-trace-jit-wave-bridge
                      model-fingerprint: #x11223344556677
                      anchor-window: 6 lo-anchor-window: 4
                      promote-hits: 2 learn-span-len: 12
                      quotient-opt: qs)))
          (%harvest-session! br-q anc-a span)
          (%harvest-session! br-q anc-a span)
          (trace-jit-bridge-reset-context! br-q)
          (trace-jit-bridge-seed-tokens! br-q anc-b #t)
          (let-values (((n hit?) (trace-jit-bridge-propose-chain! br-q 10 out-t out-p 16 #f #f #f)))
            (check hit? => #t)
            (check (fx> n 1) => #t)
            ;; Verify strict idempotence of EVERY proposed draft token `out-t[1 .. n-1]`
            (let lp ((i 1))
              (when (fx< i n)
                (check (quotient-token-idempotent? qs (s32vector-ref out-t i)) => #t)
                (lp (fx+ i 1))))
            (let ((st (trace-jit-bridge-stats br-q)))
              (check (cdr (assq 'canonical-mode? st)) => #t)
              (check (fx>= (cdr (assq 'quotient-hits st)) 1) => #t))))))

    (test-case "Theorem 48b & [RED-NEG 46..47]: Mode-isolated < 256 B gossip & idempotence gate"
      (let* ((qs     (%make-synthetic-prose-quotient-session))
             (mfp    #x5566778899AABB)
             (anc-a  '(2 4 5 7 9 10))
             (anc-b  '(1 3 5 6 8 10))
             (span   '(11 12 13 14 9 7 4 15 16 17 18 19))
             (src-q  (create-trace-jit-wave-bridge
                       model-fingerprint: mfp anchor-window: 6 lo-anchor-window: 4
                       promote-hits: 2 learn-span-len: 12 quotient-opt: qs))
             (src-r  (create-trace-jit-wave-bridge
                       model-fingerprint: mfp anchor-window: 6 lo-anchor-window: 4
                       promote-hits: 2 learn-span-len: 12))
             (peer-r (create-trace-jit-wave-bridge
                       model-fingerprint: mfp anchor-window: 6 lo-anchor-window: 4
                       promote-hits: 2 learn-span-len: 12))
             (peer-q (create-trace-jit-wave-bridge
                       model-fingerprint: mfp anchor-window: 6 lo-anchor-window: 4
                       promote-hits: 2 learn-span-len: 12 quotient-opt: qs)))
        ;; Accumulate `k = 8` distinct sessions in both bridges
        (do ((k 0 (fx+ k 1))) ((fx>= k 8))
          (%harvest-session! src-q anc-a span)
          (%harvest-session! src-r anc-a span))
        (let ((q-frames (trace-jit-bridge-export-gossip-frames src-q min-k: 8))
              (r-frames (trace-jit-bridge-export-gossip-frames src-r min-k: 8)))
          (check (pair? q-frames) => #t)
          (check (pair? r-frames) => #t)
          ;; Every frame strictly < 256 B with accurate canonical bit
          (for-each (lambda (f)
                      (check (fx<= (u8vector-length f) 256) => #t)
                      (check (trace-jit-gossip-frame-canonical? f) => #t))
                    q-frames)
          (for-each (lambda (f)
                      (check (fx<= (u8vector-length f) 256) => #t)
                      (check (trace-jit-gossip-frame-canonical? f) => #f))
                    r-frames)
          ;; [RED-NEG 47a]: Strict peer MUST REJECT canonical gossip frames fail-closed!
          (let-values (((ok? why) (trace-jit-bridge-admit-gossip-frame! peer-r (car q-frames))))
            (check ok? => #f)
            (check why => 'quotient-mode-mismatch))
          ;; [RED-NEG 47b]: Canonical peer MUST REJECT raw gossip frames fail-closed!
          (let-values (((ok? why) (trace-jit-bridge-admit-gossip-frame! peer-q (car r-frames))))
            (check ok? => #f)
            (check why => 'quotient-mode-mismatch))
          ;; [RED-NEG 46]: Canonical frame carrying a NON-IDEMPOTENT token (`2` = " However") -> REJECT!
          (let* ((bad-cart  (make-trace-cartridge
                              (trace-jit-anchor-hash '(1 3 5 6 8 10) 6)
                              '#u32(11 2 13 14 15 16) 8 8 0 0 #t #f))
                 (bad-frame (trace-jit-encode-gossip-frame mfp bad-cart anchor-window: 6)))
            (let-values (((ok? why) (trace-jit-bridge-admit-gossip-frame! peer-q bad-frame)))
              (check ok? => #f)
              (check why => 'non-idempotent-canonical-frame)))
          ;; Valid canonical peer ADMITS canonical gossip frames & hits variant anchor B!
          (let-values (((ok-n rej-n) (trace-jit-bridge-admit-gossip-batch! peer-q q-frames)))
            (check (fx>= ok-n 1) => #t)
            (check rej-n => 0)
            (let ((out-t (make-s32vector 16 0))
                  (out-p (make-s32vector 16 -1)))
              (trace-jit-bridge-reset-context! peer-q)
              (trace-jit-bridge-seed-tokens! peer-q anc-b #t)
              (let-values (((n hit?) (trace-jit-bridge-propose-chain! peer-q 10 out-t out-p 16 #f #f #f)))
                (check hit? => #t)
                (check (fx> n 1) => #t)))))))

    (test-case "POO/CLOS-MOP extensibility: custom TraceJitCascadePolicy. subclass & mode-switch isolation"
      (let* ((qs   (%make-synthetic-prose-quotient-session))
             (anc  '(2 4 5 7 9 10))
             (span '(11 12 13 14 15 16 17 18 19 1 3 5))
             (out-t (make-s32vector 16 0))
             (out-p (make-s32vector 16 -1)))
        ;; Verify dynamic mode switching isolates strict vs quotient tables cleanly
        (let ((br (create-trace-jit-wave-bridge
                    model-fingerprint: #xCAFEBABE001122
                    anchor-window: 6 lo-anchor-window: 4
                    promote-hits: 2 learn-span-len: 12)))
          (%harvest-session! br anc span)
          (%harvest-session! br anc span)
          (check (cdr (assq 'canonical-mode? (trace-jit-bridge-stats br))) => #f)
          (check (fx>= (cdr (assq 'active-cartridges (trace-jit-bridge-stats br))) 1) => #t)
          ;; Switch to opt-in canonical-quotient mode -> clean disjoint table (0 strict leakage!)
          (trace-jit-bridge-set-quotient! br qs)
          (check (cdr (assq 'canonical-mode? (trace-jit-bridge-stats br))) => #t)
          (check (cdr (assq 'active-cartridges (trace-jit-bridge-stats br))) => 0)
          ;; Switch back to strict mode -> original strict cartridges intact!
          (trace-jit-bridge-set-quotient! br #f)
          (check (cdr (assq 'canonical-mode? (trace-jit-bridge-stats br))) => #f)
          (check (fx>= (cdr (assq 'active-cartridges (trace-jit-bridge-stats br))) 1) => #t))
        ;; Verify custom POO subclass disables fast-default shortcut and overrides CLOS-MOP method!
        (let ()
          (.def (CustomColdMoeCascadePolicy. self [TraceJitCascadePolicy.])
            moe-allow-cold-lo4?: #t)
          (let ((br-custom (create-trace-jit-wave-bridge
                             model-fingerprint: #xCAFEBABE001123
                             cascade-policy: CustomColdMoeCascadePolicy.)))
            (check (trace-jit-wave-bridge-fast-default-policy? br-custom) => #f)
            (check (trace-jit-maxwell-admit-lo? CustomColdMoeCascadePolicy. 0 0 #t #f) => #t)
            (check (trace-jit-maxwell-admit-lo? TraceJitCascadePolicy. 0 0 #t #f) => #f)
            (let-values (((n hit?) (trace-jit-bridge-propose-chain! br-custom 10 out-t out-p 16 #f #t #f)))
              (check hit? => #f)
              (check n => 1))))))))
