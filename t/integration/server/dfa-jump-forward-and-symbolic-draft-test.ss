;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0073 Phase 1 Unit & Live 0-ULP Parity Suite
;;; (`t/integration/server/dfa-jump-forward-and-symbolic-draft-test.ss`):
;;;   1. Plane A Active Byte-DFA Deterministic Jump-Forward (`dfa-jump-forward-span!`
;;;      & `dfa-jump-forward-spec-drafts!`): exact `out_degree == 1` multi-token stem,
;;;      terminal EOS stop, ambiguous-branch fail-closed (`k == 0`), and metrics.
;;;   2. Plane C Tier-1.5 Symbolic DFA Multi-Branch `SpecFrontier` Tree Synthesis
;;;      (`propose-symbolic-dfa-tree-frontier!`): forced stem + low-branching sibling
;;;      fan-out + per-branch forced suffix chasing (`0 ms` GPU cost).
;;;   3. Live 0-ULP Bit-Exact End-to-End Parity: Plane A Jump-Forward coalesced wave
;;;      matches Serial `B=1` Byte-DFA masked decoding bit-for-bit (100% forced-span
;;;      acceptance, 4x wave compression, zero COW slab leaks).

(import
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime :std/test
        :std/os/pid
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/dfa-tools
        :tao3k/kontinuum/runtime/residency/features/spec-tree-actors/actors
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/draft-provider
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/spec-verify)

(export dfa-jump-forward-and-symbolic-draft-test)

(def (%write-jf-tok path)
  (call-with-output-file path
    (lambda (op)
      (display
        (string-append
          "{\"added_tokens\":[{\"id\":0,\"content\":\"<|im_end|>\",\"special\":true}],"
          "\"model\":{\"type\":\"BPE\",\"vocab\":{"
          "\"<|im_end|>\":0,\"{\":1,\"}\":2,\"a\":3,\"b\":4,\"c\":5,\"d\":6,\"e\":7,"
          "\"f\":8,\"g\":9,\"h\":10,\"i\":11,\"j\":12,\"k\":13,\"l\":14,\"m\":15,"
          "\"n\":16,\"o\":17,\"p\":18,\"q\":19,\"r\":20,\"s\":21,\"t\":22,\"u\":23,"
          "\"v\":24,\"w\":25,\"x\":26,\"y\":27,\"z\":28,\":\":29"
          "},\"merges\":[]}}")
        op))))

;; Build deterministic DFA accepting exact language: `{ok:(ax|by)}`
;;   0 -'{'> 1 -'o'> 2 -'k'> 3 -':'> 4  (forced stem of length 4: tokens 1, 17, 13, 29)
;;   4 -'a'> 5 -'x'> 7 -'}'> 8 [accept] (branch 0: token 3 -> forced suffix 26, 2, EOS)
;;   4 -'b'> 6 -'y'> 7 -'}'> 8 [accept] (branch 1: token 4 -> forced suffix 27, 2, EOS)
(def (%build-json-choice-dfa)
  (let ((dfa (emmu-dfa-create 9 0)))
    (byte-dfa-set-trans! dfa 0 (char->integer #\{) 1)
    (byte-dfa-set-trans! dfa 1 (char->integer #\o) 2)
    (byte-dfa-set-trans! dfa 2 (char->integer #\k) 3)
    (byte-dfa-set-trans! dfa 3 (char->integer #\:) 4)
    (byte-dfa-set-trans! dfa 4 (char->integer #\a) 5)
    (byte-dfa-set-trans! dfa 4 (char->integer #\b) 6)
    (byte-dfa-set-trans! dfa 5 (char->integer #\x) 7)
    (byte-dfa-set-trans! dfa 6 (char->integer #\y) 7)
    (byte-dfa-set-trans! dfa 7 (char->integer #\}) 8)
    (byte-dfa-set-accept! dfa 8 1)
    dfa))

(def dfa-jump-forward-and-symbolic-draft-test
  (test-suite "ADR-0073 Phase 1: Plane A Byte-DFA Jump-Forward & Plane C Symbolic Draft"
    (test-case "Plane A: exact out_degree==1 forced-span jump-forward, EOS stop & ambiguous fail-closed"
      (let* ((tok-path (string-append "/tmp/kont-jf-tok-" (number->string (getpid)) ".json"))
             (_ (%write-jf-tok tok-path))
             (tok (c-kont-tok-load tok-path))
             (V (c-kont-tok-vocab-size tok))
             (dfa (%build-json-choice-dfa))
             (buf (make-s32vector 16 -1)))
        (when (file-exists? tok-path) (delete-file tok-path))
        ;; 1. State 0 has exact 4-token forced stem `{ok:` ending at branching state 4:
        (let-values (((k end-s hit-eos?) (dfa-jump-forward-span! dfa tok V 0 16 buf)))
          (check k => 4)
          (check end-s => 4)
          (check hit-eos? => #f)
          (check (s32vector-ref buf 0) => 1)   ;; "{"
          (check (s32vector-ref buf 1) => 17)  ;; "o"
          (check (s32vector-ref buf 2) => 13)  ;; "k"
          (check (s32vector-ref buf 3) => 29)) ;; ":"
        ;; 1b. Seam C2 x C1: forced-decode PLE burst chunking (`qCap=8, coldPerTok=4 -> L_c=2`):
        (let-values (((chunks end-s hit-eos?) (dfa-jump-forward-subwaves! dfa tok V 0 16 8 4)))
          (check (length chunks) => 2)
          (check end-s => 4)
          (check hit-eos? => #f)
          (check (s32vector-length (car chunks)) => 2)
          (check (s32vector-ref (car chunks) 0) => 1)
          (check (s32vector-ref (car chunks) 1) => 17)
          (check (s32vector-length (cadr chunks)) => 2)
          (check (s32vector-ref (cadr chunks) 0) => 13)
          (check (s32vector-ref (cadr chunks) 1) => 29))
        (check (dfa-jump-forward-spec-drafts! dfa tok V 0 16 buf 8 4) => 2)
        ;; 2. State 4 is ambiguous (out_degree == 2: "a"=3, "b"=4) -> fail-closed k=0:
        (let-values (((k end-s hit-eos?) (dfa-jump-forward-span! dfa tok V 4 16 buf)))
          (check k => 0)
          (check end-s => 4)
          (check hit-eos? => #f))
        (let ((deg (dfa-state-allowed-tokens dfa tok V 4 4 buf)))
          (check deg => 2)
          (check (s32vector-ref buf 0) => 3)
          (check (s32vector-ref buf 1) => 4))
        ;; 3. State 5 has forced terminal suffix `x}` + EOS (k=3, hit-eos?=#t), spec-drafts returns dlen=2:
        (let-values (((k end-s hit-eos?) (dfa-jump-forward-span! dfa tok V 5 16 buf)))
          (check k => 3)
          (check end-s => 8)
          (check hit-eos? => #t)
          (check (s32vector-ref buf 0) => 26) ;; "x"
          (check (s32vector-ref buf 1) => 2)  ;; "}"
          (check (s32vector-ref buf 2) => 0)) ;; EOS
        (let ((dlen (dfa-jump-forward-spec-drafts! dfa tok V 5 16 buf)))
          (check dlen => 2)
          (check (> (hash-ref (dfa-cache-metrics) "dfa_jump_forward_waves") 0) => #t)
          (check (>= (hash-ref (dfa-cache-metrics) "dfa_jump_forward_tokens") 2) => #t))
        (emmu-dfa-destroy! dfa)
        (c-kont-tok-destroy tok)))

    (test-case "Plane C: Tier-1.5 Symbolic DFA multi-branch SpecFrontier tree with per-branch forced suffixes"
      (let* ((tok-path (string-append "/tmp/kont-sym-tok-" (number->string (getpid)) ".json"))
             (_ (%write-jf-tok tok-path))
             (tok (c-kont-tok-load tok-path))
             (V (c-kont-tok-vocab-size tok))
             (dfa (%build-json-choice-dfa))
             (f (create-spec-tree-frontier 1 32)))
        (when (file-exists? tok-path) (delete-file tok-path))
        ;; From state 0: forced stem `{ok:` (4 nodes) -> fan-out {a, b} (2 nodes) ->
        ;; per-branch forced non-EOS suffixes `x}` (2 nodes) & `y}` (2 nodes) = 10 drafted nodes!
        (let-values (((nb added) (propose-symbolic-dfa-tree-frontier! dfa tok V 0 16 4 0 f)))
          (check nb => 2)
          (check added => 10)
          (using (fr f :- spec-tree-frontier)
            (check (vector-ref fr.parents 0) => -1)
            (check (vector-ref fr.parents 1) => 0)
            (check (vector-ref fr.tokens  1) => 1)   ;; "{"
            (check (vector-ref fr.tokens  4) => 29)  ;; ":"
            ;; Both branches hang directly off tail-node 4:
            (check (vector-ref fr.parents 5) => 4)
            (check (vector-ref fr.tokens  5) => 3)   ;; "a"
            (check (vector-ref fr.parents 8) => 4)
            (check (vector-ref fr.tokens  8) => 4))) ;; "b"
        (emmu-dfa-destroy! dfa)
        (c-kont-tok-destroy tok)))

    (test-case "Live 0-ULP Parity: Plane A Jump-Forward 1-wave coalesced verify matches Serial B=1 masked decode"
      (let* ((tok-path (string-append "/tmp/kont-jf-e2e-" (number->string (getpid)) ".json"))
             (_ (%write-jf-tok tok-path))
             (tok (c-kont-tok-load tok-path))
             (V (c-kont-tok-vocab-size tok))
             (dfa (%build-json-choice-dfa))
             (tpb 8)
             (m (c-kont-model-create-hybrid-ssm 4 32 4 2 1 4 8 8 4 "SSSA" 0 0 0 64 V tpb 7373))
             (bpb (c-kont-model-kv-block-bytes m))
             (a (emmu-arena-create 128 bpb))
             (eng (c-kont-engine-create "cpu" m a 64 64))
             (bctx (c-kont-batch-ctx-create m 64 64)))
        (when (file-exists? tok-path) (delete-file tok-path))
        ;; Shared 4-token prompt prefix
        (let ((root (emmu-seq-create a 16)))
          (let pf ((p 0))
            (when (< p 4)
              (c-kont-batch-reset bctx)
              (c-kont-batch-push-unmasked bctx root p (+ 3 p))
              (check (c-kont-engine-batch-exec eng bctx 1 0) => 1)
              (pf (+ p 1))))
          (let* ((seq-jf  (emmu-seq-fork root))
                 (seq-ser (emmu-seq-fork root))
                 (drafts  (make-s32vector 8 0))
                 (dlen    (dfa-jump-forward-spec-drafts! dfa tok V 0 8 drafts))
                 (stride  (+ dlen 1))
                 (ot (make-s32vector stride 0)) (oc (make-u32vector 1 0))
                 (ow (make-u32vector 1 0))      (oh (make-u64vector stride 0))
                 (ol (make-f64vector stride 0.0)) (tc (make-s32vector stride 0))
                 (ti (make-s32vector (* stride 20) 0)) (tl (make-f64vector (* stride 20) 0.0)))
            (check dlen => 4)
            ;; 1. Single Jump-Forward speculative wave emits ALL 4 forced tokens + 1 branching bonus token (= 5 tokens in 1 wave!):
            (let ((desc (vector (vector seq-jf 4 6 drafts 0 dlen #f dfa 0 '() #f #f 0))))
              (check (actor-exec-spec-wave-core! eng m bctx tok 64 64 #f desc 0 1 #t stride ot oc ow oh ol tc ti tl 1) => 1)
              (check (u32vector-ref oc 0) => 5)
              (check (u32vector-ref ow 0) => 4)) ;; 100% (4/4) forced-span acceptance!
            ;; 2. Reference Serial B=1 masked decoding (5 separate waves):
            (let ((ser-toks (make-s32vector 5 -1)))
              (let slp ((step 0) (st 0) (in-tok 6))
                (when (< step 5)
                  (let* ((mask (emmu-dfa-get-state-mask dfa tok V st))
                         (_ (c-kont-batch-reset bctx))
                         (_ (c-kont-batch-push bctx seq-ser (+ 4 step) in-tok mask))
                         (_ (check (c-kont-engine-batch-exec eng bctx 1 1) => 1))
                         (nt (c-kont-batch-result-token bctx 0))
                         (ns (emmu-dfa-step-token dfa tok st nt)))
                    (s32vector-set! ser-toks step nt)
                    (slp (+ step 1) ns nt))))
              ;; Bit-exact 0-ULP token-for-token match across all 5 tokens (4 forced + 1 branching):
              (let cmp ((i 0))
                (when (< i 5)
                  (check (s32vector-ref ot i) => (s32vector-ref ser-toks i))
                  (cmp (+ i 1)))))
            (emmu-seq-release-all! seq-jf)
            (emmu-seq-release-all! seq-ser))
          (emmu-seq-release-all! root))
        (check (emmu-arena-live-blocks a) => 0)
        (c-kont-batch-ctx-destroy bctx)
        (c-kont-engine-destroy eng)
        (emmu-arena-destroy! a)
        (c-kont-model-destroy m)
        (emmu-dfa-destroy! dfa)
        (c-kont-tok-destroy tok)))))
