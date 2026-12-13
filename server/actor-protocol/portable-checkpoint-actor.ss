;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Portable Cross-Node Unified Checkpoint Migration & Semantic Repair Actor
;;; (`server/actor-protocol/portable-checkpoint-actor.ss`).
;;;
;;; Bridges intra-node `UnifiedCheckpointProtocol` + `O(1)` persistent
;;; prefix-segment COW + Byte-DFA with custody-isolated Tier-3 shared disk so
;;; a multi-clause reasoning branch can:
;;;   1. Execute prompt + verified prefix on Node A, persist all full blocks of
;;;      `prompt + accepted prefix` into custody-isolated Tier-3 shared storage,
;;;      and export a wire-clean `PortableCheckpointDescriptor`.
;;;   2. Survive hard OS `SIGKILL` of Node A and migrate onto Node B (already
;;;      booted, zero local HBM state for this branch):
;;;      - Validate all 6 checkpoint boundaries fail-closed (`custody-mismatch`,
;;;        `producer-digest-mismatch`, output monotonicity, external receipts,
;;;        fresh generation on fact change) BEFORE allocating any HBM slab.
;;;      - Peer-discover & SHA-256-verify all full blocks of `prompt + prefix`
;;;        directly from Tier-3 shared storage.
;;;      - Replay strictly the `< tokens_per_block` partial tail tokens, jump
;;;        directly to `descriptor.dfa-state`, and execute SRFI-226 delimited
;;;        semantic suffix repair with exact `live_cow_slabs == slabs_before`.

(import
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime :std/actor
        :std/control
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-arena-runtime
        :tao3k/kontinuum/server/http-plane/http-json
        :tao3k/kontinuum/reasoning/temporal-causality/store
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-scope/scope
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-disk-store/store
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/runtime/residency/features/checkpoint-protocol/protocol
        :tao3k/kontinuum/server/actor-protocol/semantic-repair-actor
        :tao3k/kontinuum/compiler/contract-decoder/dfa-compiler)

(export capture-portable-checkpoint-actor!
        resume-portable-checkpoint-actor!)

(def %portable-ckpt-tag (make-continuation-prompt-tag 'kont-portable-ckpt))

(def (%al-get (al : :list) (k : :symbol) (defval #f))
  (let ((p (and (list? al) (assq k al))))
    (if p (cdr p) defval)))

(def (%ascii-down (c : :char))
  => :char
  (let ((code (char->integer c)))
    (if (and (fx>= code 65) (fx<= code 90))
      (integer->char (fx+ code 32))
      c)))

(def (%str-contains-ci? (hay : :string) (needle : :string))
  => :boolean
  (let ((hlen (string-length hay))
        (nlen (string-length needle)))
    (cond
     ((or (fx= nlen 0) (fx> nlen hlen)) #f)
     (else
      (let ((lim (fx- hlen nlen)))
        (let outer ((i 0 :- :fixnum))
          (if (fx> i lim)
            #f
            (let inner ((j 0 :- :fixnum))
              (cond
               ((fx= j nlen) #t)
               ((char=? (%ascii-down (string-ref hay (fx+ i j)))
                        (%ascii-down (string-ref needle j)))
                (inner (fx+ j 1)))
               (else (outer (fx+ i 1))))))))))))

(def (%exec-wave! (s : server-state) (compute-logits : :fixnum))
  => :fixnum
  (if (fx= (c-kont-engine-supports-async-pipeline s.engine) 1)
    (let ((ticket (c-kont-engine-batch-submit-async
                    s.engine s.bctx s.deterministic-gemm compute-logits)))
      (if ticket
        (await-engine-ticket-coop! s ticket s.bctx)
        -1))
    (c-kont-engine-batch-exec s.engine s.bctx s.deterministic-gemm compute-logits)))

(def (%prefill-range! (s : server-state) (seq : :t)
                      (tvec : :vector) (start-pos : :fixnum) (end-pos : :fixnum))
  => :boolean
  (let ((chunk (fxmax 1 (fxmin 64 s.prefill-chunk))))
    (let lp ((pos start-pos :- :fixnum))
      (if (fx>= pos end-pos)
        #t
        (let ((hi (fxmin end-pos (fx+ pos chunk))))
          (c-kont-batch-reset s.bctx)
          (let push-lp ((i pos :- :fixnum))
            (when (fx< i hi)
              (c-kont-batch-push-unmasked s.bctx seq i (vector-ref tvec i))
              (push-lp (fx+ i 1))))
          (let ((rc (%exec-wave! s 0)))
            (if (fx> rc 0)
              (lp hi)
              #f)))))))

(def (%decode-one! (s : server-state) (seq : :t)
                   (pos : :fixnum) (in-tok : :fixnum) (mask :? :t))
  => :fixnum
  (c-kont-batch-reset s.bctx)
  (if mask
    (c-kont-batch-push s.bctx seq pos in-tok mask)
    (c-kont-batch-push-unmasked s.bctx seq pos in-tok))
  (let ((rc (%exec-wave! s 1)))
    (if (fx> rc 0)
      (c-kont-batch-result-token s.bctx 0)
      -1)))

(def (%ban-substr-variants! (tok : :t) (bs : :t) (sub : :string))
  => :fixnum
  (let* ((n (c-kont-tok-filter-bitset-ban-substr tok bs sub))
         (len (string-length sub)))
    (if (fx>= len 4)
      (fx+ n (c-kont-tok-filter-bitset-ban-substr tok bs (substring sub 0 3)))
      n)))

(def (%capture-portable-direct! (st : server-state)
                                (req-id : :string)
                                (prompt-str : :string)
                                (dfa-regex : :string)
                                (ckpt-delim :? :string)
                                (prefix-max-steps : :fixnum))
  => :list
  (using (s st :- server-state)
    (let* ((t0 (now-s))
           (V (c-kont-model-vocab-size s.model))
           (eos (c-kont-tok-eos-id s.tok))
           (pvec (c-kont-tok-encode-vector s.tok prompt-str))
           (plen (vector-length pvec))
           (max-blocks (fx+ (fxquotient s.max-seq-len (fxmax 1 s.tokens-per-block)) 4))
           (slabs-before (emmu-arena-live-blocks s.arena))
           (scope (default-kv-scope "1:0:1:16"))
           (scope-key (kv-scope-composite-scope-key scope))
           (dfa (compile-regex->c-dfa (parse-regex-string dfa-regex)))
           (work-seq #f))
      (unwind-protect
        (begin
          (set! work-seq (emmu-seq-create s.arena max-blocks))
          (unless (and work-seq (fx> plen 0) (%prefill-range! s work-seq pvec 0 (fx- plen 1)))
            (error "Portable checkpoint capture prefill failed" req-id plen))
          (let* ((start-dfa (byte-dfa-start-state dfa))
                 (p-lim (fxmax 1 prefix-max-steps))
                 (pref-res
                  (let lp ((pos (fx- plen 1) :- :fixnum)
                           (in-tok (vector-ref pvec (fx- plen 1)) :- :fixnum)
                           (dstate start-dfa :- :fixnum)
                           (step 0 :- :fixnum)
                           (rev-mat '() :- :list)
                           (rev-gen '() :- :list)
                           (txt "" :- :string))
                    (if (fx>= step p-lim)
                      (vector pos in-tok dstate (reverse rev-mat) (reverse rev-gen) txt)
                      (let* ((dfa-bs (emmu-dfa-get-state-mask dfa s.tok V dstate))
                             (out-tok (%decode-one! s work-seq pos in-tok dfa-bs)))
                        (if (or (fx< out-tok 0) (fx= out-tok eos))
                          (vector pos in-tok dstate (reverse rev-mat) (reverse rev-gen) txt)
                          (let* ((piece (c-kont-tok-decode-piece s.tok out-tok))
                                 (ntxt (string-append txt piece))
                                 (ndfa (emmu-dfa-step-token dfa s.tok dstate out-tok))
                                 ;; `in-tok` was just materialized into KV at `pos`;
                                 ;; `out-tok` becomes the new `pending-input-tok` at `pos + 1`.
                                 (nmat (cons in-tok rev-mat))
                                 (ngen (cons out-tok rev-gen))
                                 (npos (fx+ pos 1)))
                            (if (or (fx< ndfa 0)
                                    (and ckpt-delim
                                         (fx> (string-length ckpt-delim) 0)
                                         (%str-contains-ci? ntxt ckpt-delim)))
                              (vector npos out-tok (if (fx>= ndfa 0) ndfa dstate)
                                      (reverse nmat) (reverse ngen) ntxt)
                              (lp npos out-tok ndfa (fx+ step 1) nmat ngen ntxt))))))))
                 (ckpt-pos (vector-ref pref-res 0))
                 (ckpt-tok (vector-ref pref-res 1))
                 (ckpt-dfa-state (vector-ref pref-res 2))
                 (gen-mat-ids (vector-ref pref-res 3))
                 (prefix-gen-ids (vector-ref pref-res 4))
                 (prefix-txt (vector-ref pref-res 5))
                 ;; Build exact materialized token vector `[0 .. ckpt-pos - 1]`:
                 ;; `pvec[0 .. plen - 2]` followed by `gen-mat-ids` (length == ckpt-pos).
                 (all-mat-vec (make-vector ckpt-pos 0)))
            (let cp ((i 0 :- :fixnum))
              (when (fx< i (fx- plen 1))
                (vector-set! all-mat-vec i (vector-ref pvec i))
                (cp (fx+ i 1))))
            (let cp2 ((xs gen-mat-ids :- :list) (idx (fx- plen 1) :- :fixnum))
              (when (pair? xs)
                (vector-set! all-mat-vec idx (car xs))
                (cp2 (cdr xs) (fx+ idx 1))))
            (let* ((persisted-blks
                    (if (kv-disk-store-enabled?)
                      (kv-disk-persist-prefix! work-seq all-mat-vec ckpt-pos scope-key)
                      0))
                   (cap-ms (* (- (now-s) t0) 1000.0)))
              (emmu-seq-release-all! work-seq)
              (set! work-seq #f)
              (let ((slabs-after (emmu-arena-live-blocks s.arena)))
                (unless (fx= slabs-after slabs-before)
                  (error "Portable checkpoint capture leaked COW slabs" slabs-before slabs-after))
                (make-portable-checkpoint-descriptor
                  branch-id: req-id
                  generation: 1
                  origin-backend: (c-kont-engine-backend-name s.engine)
                  state-kind: (model-state-kind->symbol (c-kont-model-state-kind s.model))
                  materialized-kv-pos: ckpt-pos
                  pending-input-tok: ckpt-tok
                  all-materialized-tokens: (vector->list all-mat-vec)
                  prompt-len: plen
                  prefix-gen-count: (length prefix-gen-ids)
                  prefix-text: prefix-txt
                  dfa-regex: dfa-regex
                  dfa-state: ckpt-dfa-state
                  sampler-seed: 0
                  sampler-step: (length prefix-gen-ids)
                  sampling-mode: 'greedy
                  custody-mode: (if s.linear-0ulp? 'audit-0ulp 'fast-commodity)
                  linear-mode: s.linear-mode
                  producer-digest: s.model-name
                  kv-scope-key: scope-key
                  fact-revision: 0
                  committed-output-pos: 0
                  external-receipt-count: (fact-store-write-count s.facts)
                  disk-persisted-blocks: persisted-blks
                  capture-ms: cap-ms
                  frame-code-digest: (compute-frame-ast-digest
                                       (list 'portable-unified-checkpoint-v1
                                             (model-state-kind->symbol (c-kont-model-state-kind s.model))
                                             dfa-regex
                                             s.linear-mode))
                  frame-schema-epoch: 1
                  demand-read-set: (let ((dm (actor-context-ref 'continuation-demand)))
                                     (if (frame-demand-descriptor? dm)
                                       (frame-demand-descriptor-read-set dm)
                                       '()))
                  demand-dep-positions: (let ((dm (actor-context-ref 'continuation-demand)))
                                          (if (frame-demand-descriptor? dm)
                                            (frame-demand-descriptor-dep-positions dm)
                                            '()))
                  demand-opaque-top?: (let ((dm (actor-context-ref 'continuation-demand)))
                                        (and (frame-demand-descriptor? dm)
                                             (frame-demand-descriptor-opaque-top? dm)))
                  capture-kt: (registry-kt-epoch (or (current-continuation-registry)
                                                     (default-continuation-registry))))))))
        (begin
          (when work-seq (emmu-seq-release-all! work-seq) (set! work-seq #f))
          (emmu-dfa-destroy! dfa))))))

(def (%resume-portable-direct! (st : server-state)
                               (desc : :list)
                               (max-toks : :fixnum)
                               (forbidden-substr :? :string)
                               (retract-first? : :boolean)
                               (max-repairs : :fixnum)
                               (cur-fact-rev : :fixnum)
                               (cur-committed-pos : :fixnum)
                               (cur-receipts : :fixnum)
                               (next-gen : :fixnum)
                               (expected-frame-digest : :string := "")
                               (min-schema-epoch : :fixnum := 0)
                               (cur-tool-floor : :fixnum := 0))
  => :list
  (using (s st :- server-state)
    (let ((state-kind (model-state-kind->symbol (c-kont-model-state-kind s.model))))
    (let-values (((ok? reason)
                  (portable-checkpoint-validate
                    desc
                    receiver-requires-0ulp?: s.linear-0ulp?
                    expected-state-kind: state-kind
                    current-producer-digest: s.model-name
                    current-committed-pos: cur-committed-pos
                    current-external-receipts: cur-receipts
                    current-fact-revision: cur-fact-rev
                    next-generation: next-gen
                    current-tool-commit-floor: cur-tool-floor
                    expected-frame-code-digest: expected-frame-digest
                    target-min-schema-epoch: min-schema-epoch
                    target-registry: (or (current-continuation-registry)
                                         (default-continuation-registry)))))
      (if (not ok?)
        `((accepted . #f)
          (rejected-reason . ,reason)
          (live-cow-slabs . ,(emmu-arena-live-blocks s.arena)))
        (let* ((t-all0 (now-s))
               (V (c-kont-model-vocab-size s.model))
               (eos (c-kont-tok-eos-id s.tok))
               (branch-id (%al-get desc 'branch-id "migrated"))
               (mat-pos (%al-get desc 'materialized-kv-pos 0))
               (pend-tok (%al-get desc 'pending-input-tok -1))
               (mat-vec (list->vector (%al-get desc 'all-materialized-tokens '())))
               (prefix-txt (%al-get desc 'prefix-text ""))
               (prefix-gen-n (%al-get desc 'prefix-gen-count 0))
               (dfa-regex (%al-get desc 'dfa-regex ".*"))
               (ckpt-dfa-state (%al-get desc 'dfa-state 0))
               (scope-key (%al-get desc 'kv-scope-key (kv-scope-composite-scope-key (default-kv-scope "1:0:1:16"))))
               (ckpt-gen (%al-get desc 'generation 1))
               (ckpt-fact-rev (%al-get desc 'fact-revision 0))
               (ckpt-receipts (%al-get desc 'external-receipt-count 0))
               (max-blocks (fx+ (fxquotient s.max-seq-len (fxmax 1 s.tokens-per-block)) 4))
               (slabs-before (emmu-arena-live-blocks s.arena))
               (dfa (compile-regex->c-dfa (parse-regex-string dfa-regex)))
               (ban-bs (emmu-bitset-create V))
               (step-bs (emmu-bitset-create V))
               (work-seq #f)
               (ckpt #f)
               (branch-seq #f))
          (unwind-protect
            (begin
              (emmu-bitset-set-all! ban-bs)
              ;; Step 1: Hydrate ALL full blocks (`floor(mat-pos / tpb)`) from custody-isolated Tier-3 disk!
              (let-values (((disk-seq loaded-blks disk-ms)
                            (if (kv-disk-store-enabled?)
                              (kv-disk-restore-prefix! s.arena max-blocks mat-vec (fx+ mat-pos 1) scope-key)
                              (values #f 0 0.0))))
                (set! work-seq (or disk-seq (emmu-seq-create s.arena max-blocks)))
                (unless work-seq
                  (error "Portable checkpoint resume failed to allocate sequence" branch-id))
                ;; Step 2: Replay ONLY the partial tail `< tokens_per_block` tokens `[hydrated .. mat-pos - 1]`!
                (let* ((hydrated-toks (fx* loaded-blks s.tokens-per-block))
                       (tail-replayed (fxmax 0 (fx- mat-pos hydrated-toks)))
                       (t-tail0 (now-s)))
                  (when (fx< hydrated-toks mat-pos)
                    (unless (%prefill-range! s work-seq mat-vec hydrated-toks mat-pos)
                      (error "Portable checkpoint tail replay failed" branch-id hydrated-toks mat-pos)))
                  (let* ((tail-ms (* (- (now-s) t-tail0) 1000.0))
                         (suf-budget (fxmax 4 (fx- max-toks prefix-gen-n)))
                         (eff-gen (fxmax ckpt-gen next-gen)))
                    ;; Capture local Unified Checkpoint using O(1) persistent prefix-segment COW!
                    (set! ckpt (capture-unified-checkpoint!
                                 branch-id: branch-id
                                 incarnation: 2
                                 generation: eff-gen
                                 prompt-tag-name: 'kont-portable-ckpt
                                 prompt-tag: %portable-ckpt-tag
                                 source-seq: work-seq
                                 state-kind: state-kind
                                 materialized-kv-pos: mat-pos
                                 pending-input-tok: pend-tok
                                 prefix-ids: '()
                                 prefix-text: prefix-txt
                                 dfa-state: ckpt-dfa-state
                                 sampler-seed: 0
                                 sampler-step: prefix-gen-n
                                 sampling-mode: 'greedy
                                 custody-mode: (if s.linear-0ulp? 'audit-0ulp 'fast-commodity)
                                 fact-revision: cur-fact-rev
                                 producer-digest: s.model-name
                                 kv-scope-key: scope-key
                                 committed-output-pos: cur-committed-pos
                                 external-receipt-count: (fxmax cur-receipts ckpt-receipts)))
                    (emmu-seq-release-all! work-seq)
                    (set! work-seq #f)
                    ;; Step 3: SRFI-226 delimited suffix repair loop resuming directly at `ckpt-dfa-state`!
                    (let* ((t-suf0 (now-s))
                           (res
                            (let attempt-loop ((attempt 0 :- :fixnum)
                                               (repairs 0 :- :fixnum)
                                               (viol-list '() :- :list))
                              (let* ((rview (restore-unified-checkpoint!
                                              ckpt
                                              expected-state-kind: state-kind
                                              current-producer-digest: s.model-name
                                              current-committed-pos: cur-committed-pos
                                              current-external-receipts: (fxmax cur-receipts ckpt-receipts)
                                              current-fact-revision: cur-fact-rev
                                              next-generation: (fx+ eff-gen attempt)))
                                     (cur-seq (checkpoint-restore-view-seq rview))
                                     (outcome
                                      (begin
                                        (set! branch-seq cur-seq)
                                        (with-unified-checkpoint-prompt
                                          ckpt
                                          (lambda ()
                                            (let dec ((pos mat-pos :- :fixnum)
                                                      (in-tok pend-tok :- :fixnum)
                                                      (dstate ckpt-dfa-state :- :fixnum)
                                                      (step 0 :- :fixnum)
                                                      (suf-txt "" :- :string)
                                                      (first-tok -1 :- :fixnum))
                                              (if (fx>= step suf-budget)
                                                (list 'accept (string-append prefix-txt suf-txt)
                                                      (fx= (byte-dfa-is-accept? dfa dstate) 1) pos)
                                                (let* ((dfa-bs (emmu-dfa-get-state-mask dfa s.tok V dstate))
                                                       (_ (emmu-bitset-intersect! step-bs dfa-bs ban-bs)))
                                                  (when (fx= (emmu-bitset-popcount step-bs) 0)
                                                    (abort-unified-checkpoint-prompt
                                                      ckpt (list 'viol 'dfa-unsat first-tok -1 suf-txt)))
                                                  (let ((out-tok (%decode-one! s cur-seq pos in-tok step-bs)))
                                                    (if (or (fx< out-tok 0) (fx= out-tok eos))
                                                      (list 'accept (string-append prefix-txt suf-txt)
                                                            (fx= (byte-dfa-match-utf8 dfa (string-append prefix-txt suf-txt)) 1)
                                                            pos)
                                                      (let* ((piece (c-kont-tok-decode-piece s.tok out-tok))
                                                             (nsuf (string-append suf-txt piece))
                                                             (ndfa (emmu-dfa-step-token dfa s.tok dstate out-tok))
                                                             (ftok (if (fx< first-tok 0) out-tok first-tok))
                                                             (npos (fx+ pos 1)))
                                                        (cond
                                                         ((fx< ndfa 0)
                                                          (abort-unified-checkpoint-prompt
                                                            ckpt (list 'viol 'dfa-dead ftok out-tok nsuf)))
                                                         ((and forbidden-substr
                                                               (fx> (string-length forbidden-substr) 0)
                                                               (%str-contains-ci? nsuf forbidden-substr))
                                                          (abort-unified-checkpoint-prompt
                                                            ckpt (list 'viol 'forbidden-substr ftok out-tok nsuf)))
                                                         ((and retract-first? (fx= repairs 0) (fx>= step 1))
                                                          (abort-unified-checkpoint-prompt
                                                            ckpt (list 'viol 'live-fact-retraction ftok out-tok nsuf)))
                                                         ((or (fx>= (fx+ step 1) suf-budget)
                                                              (fx= (byte-dfa-is-accept? dfa ndfa) 1))
                                                          (let ((ftxt (string-append prefix-txt nsuf)))
                                                            (list 'accept ftxt
                                                                  (fx= (byte-dfa-match-utf8 dfa ftxt) 1)
                                                                  npos)))
                                                         (else
                                                          (dec npos out-tok ndfa (fx+ step 1) nsuf ftok))))))))))
                                          (lambda (payload) payload)))))
                                (when branch-seq
                                  (emmu-seq-release-all! branch-seq)
                                  (set! branch-seq #f))
                                (if (eq? (car outcome) 'accept)
                                  (let* ((full-txt (list-ref outcome 1))
                                         (struct-ok? (list-ref outcome 2))
                                         (cand-pos (list-ref outcome 3))
                                         (sem-ok? (not (and forbidden-substr
                                                            (fx> (string-length forbidden-substr) 0)
                                                            (%str-contains-ci? full-txt forbidden-substr))))
                                         (verdict (checkpoint-commit-admissible?
                                                    ckpt
                                                    branch-generation: (fx+ eff-gen attempt)
                                                    live-generation: (fx+ eff-gen attempt)
                                                    observed-fact-revision: cur-fact-rev
                                                    live-fact-revision: cur-fact-rev
                                                    live-producer-digest: s.model-name
                                                    current-committed-pos: cur-committed-pos
                                                    candidate-output-pos: cand-pos
                                                    structural-valid?: struct-ok?
                                                    semantic-valid?: sem-ok?)))
                                    (list (checkpoint-commit-verdict-admissible? verdict)
                                          full-txt repairs (reverse viol-list)
                                          (checkpoint-commit-verdict-reason verdict)))
                                  (let ((vreason (list-ref outcome 1))
                                        (ftok (list-ref outcome 2)))
                                    (if (fx>= repairs max-repairs)
                                      (list #f (string-append prefix-txt (list-ref outcome 4))
                                            repairs (reverse (cons vreason viol-list)) 'max-repairs-exceeded)
                                      (begin
                                        (when (fx>= ftok 0) (emmu-bitset-ban! ban-bs ftok))
                                        (when (and (eq? vreason 'forbidden-substr)
                                                   forbidden-substr
                                                   (fx> (string-length forbidden-substr) 0))
                                          (%ban-substr-variants! s.tok ban-bs forbidden-substr))
                                        (attempt-loop (fx+ attempt 1) (fx+ repairs 1)
                                                      (cons vreason viol-list)))))))))
                           (suf-ms (* (- (now-s) t-suf0) 1000.0))
                           (tot-ms (* (- (now-s) t-all0) 1000.0)))
                      (release-unified-checkpoint! ckpt)
                      (set! ckpt #f)
                      (let ((slabs-after (emmu-arena-live-blocks s.arena)))
                        (unless (fx= slabs-after slabs-before)
                          (error "Portable checkpoint resume leaked COW slabs" slabs-before slabs-after))
                        `((accepted . ,(list-ref res 0))
                          (state-kind . ,state-kind)
                          (text . ,(list-ref res 1))
                          (repairs . ,(list-ref res 2))
                          (violations . ,(list-ref res 3))
                          (commit-reason . ,(list-ref res 4))
                          (migrated-from-disk-blocks . ,loaded-blks)
                          (skipped-tokens . ,hydrated-toks)
                          (tail-replayed-tokens . ,tail-replayed)
                          (materialized-kv-pos . ,mat-pos)
                          (disk-hydrate-ms . ,disk-ms)
                          (tail-replay-ms . ,tail-ms)
                          (suffix-decode-ms . ,suf-ms)
                          (total-resume-ms . ,tot-ms)
                          (live-cow-slabs . ,slabs-after))))))))
            (begin
              (when branch-seq (emmu-seq-release-all! branch-seq) (set! branch-seq #f))
              (when ckpt (release-unified-checkpoint! ckpt) (set! ckpt #f))
              (when work-seq (emmu-seq-release-all! work-seq) (set! work-seq #f))
              (emmu-bitset-destroy! step-bs)
              (emmu-bitset-destroy! ban-bs)
              (emmu-dfa-destroy! dfa)))))))))

(def (capture-portable-checkpoint-actor! (st : server-state)
                                         (req-id : :string)
                                         (prompt-str : :string)
                                         (dfa-regex : :string)
                                         (ckpt-delim :? :string)
                                         (prefix-max-steps : :fixnum))
  => :list
  (enqueue-scheduler-exclusive! st
    (lambda ()
      (%capture-portable-direct! st req-id prompt-str dfa-regex ckpt-delim prefix-max-steps))))

(def (resume-portable-checkpoint-actor! (st : server-state)
                                        (desc : :list)
                                        (max-toks : :fixnum)
                                        (forbidden-substr :? :string)
                                        (retract-first? : :boolean)
                                        (max-repairs : :fixnum)
                                        (cur-fact-rev : :fixnum)
                                        (cur-committed-pos : :fixnum)
                                        (cur-receipts : :fixnum)
                                        (next-gen : :fixnum)
                                        (expected-frame-digest : :string := "")
                                        (min-schema-epoch : :fixnum := 0)
                                        (cur-tool-floor : :fixnum := 0))
  => :list
  (enqueue-scheduler-exclusive! st
    (lambda ()
      (%resume-portable-direct!
        st desc max-toks forbidden-substr retract-first? max-repairs
        cur-fact-rev cur-committed-pos cur-receipts next-gen
        expected-frame-digest min-schema-epoch cur-tool-floor))))
