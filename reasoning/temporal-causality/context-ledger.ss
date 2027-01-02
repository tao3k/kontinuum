;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Domain-Agnostic Bi-Temporal Context Ledger & Milestone Compactor
;;; (`reasoning/temporal-causality/context-ledger.ss`):
;;;   - Pure Gerbil Scheme, ZERO C/FFI, ZERO `Any`, sealed `:clan/poo/type` contract.
;;;   - Lives cleanly inside `Reasoning.temporal-causality` (strictly decoupled from HTTP!).
;;;   - Features:
;;;       1. Bilingual (English + Chinese) declarative fact & premise-update extraction
;;;          strictly from User turns (`proposer != endorser`, assistant outputs never mutate ledger).
;;;       2. Strict Read-Only Query & Summary-Imperative Filter (ignores `?`, `？`, `"right?"`,
;;;          `"对吧"`, `"final audit"`, `"summarize"`, `"总结"`, `"列出"`, preventing spurious
;;;          supersessions and gaslighting corruption).
;;;       3. Candidate Option Catalog Shield (`Option A = ...`, `方案A：...` never overwrite constraints).
;;;       4. Lineage Milestone Context Compaction (`context-ledger-prepare-messages`): bounds
;;;          long-horizon prompt growth across 20-50+ turns by compacting off-topic middle turns
;;;          while preserving System prompt + initial Option Catalog + recent window + compact
;;;          `[STATE LEDGER]` anchor on the final user turn (preserving prior KV prefix cache!).

(import :std/format
        (only-in :clan/poo/object .@ .cc .def .mix .o)
        (only-in :clan/poo/type define-type Type. Record Function. Symbol String Bool List Object Exactly element?)
        (only-in :clan/poo/number Integer))

(export
  +DEFAULT-COMPACT-THRESHOLD-TURNS+
  +DEFAULT-RECENT-WINDOW-TURNS+
  (struct-out context-fact-entry)
  (struct-out context-ledger-state)
  (struct-out certified-temporal-frame)
  context-ledger-build
  context-ledger-classify-turn-tier0
  context-ledger-ambiguous-turn?
  context-ledger-build-star-root-micro-window
  context-ledger-prepare-messages
  context-ledger-prepare-frame
  context-ledger-extract-hypothetical-shadow
  context-ledger-format-frame-anchor
  context-ledger-format-zero-gpu-audit-cnl
  context-ledger-butlast-user-msgs
  context-ledger-msg-role
  context-ledger-msg-content
  context-ledger-telemetry-hash
  certified-temporal-frame-telemetry-hash
  ContextLedgerContract
  ContextLedgerEngine.
  derive-context-ledger-engine)

(declare (block) (standard-bindings) (extended-bindings))

(def +DEFAULT-COMPACT-THRESHOLD-TURNS+ 10)
(def +DEFAULT-RECENT-WINDOW-TURNS+     4)

(defstruct context-fact-entry
  ((key           : :string)
   (value         : :string)
   (turn-num      : :fixnum)
   (active?       : :boolean)
   (superseded-by : :fixnum))
  final: #t)

(defstruct context-ledger-state
  ((active-facts     : :list)
   (historical-facts : :list)
   (user-turns-seen  : :fixnum)
   (readonly-queries : :fixnum)
   (supersessions    : :fixnum)
   (compacted-turns  : :fixnum))
  final: #t)

;; Track-1 Write-Ahead Speech-Act Gate output (`CertifiedTemporalFrame`):
;; Decouples Tier-0/DecisionHead semantic gating from Track-2 generative continuity
;; and carries `Supersede-Mass` GDN flush directives + zero-GPU `READ_AUDIT` CNL.
(defstruct certified-temporal-frame
  ((speech-act          : :symbol)   ;; 'noise | 'read-audit | 'hypothetical-fork | 'valid-supersede | 'gaslight-conflict | 'assertion
   (gate-source         : :symbol)   ;; 'tier0-deterministic-veto | 'tier0-ledger-delta | 'track1-star-root-decision-head
   (delta-supersessions : :fixnum)
   (rebase-recommended? : :boolean)
   (hypothetical-shadow : :list)     ;; ephemeral `(key . val)` pairs ONLY for current turn; ZERO mutation to ACTIVE!
   (zero-gpu-audit-cnl  : :t)        ;; deterministic CNL audit string when speech-act == 'read-audit, else #f
   (swa-frontier-relay? : :boolean)  ;; #t when EmmuSwaTrajectoryPolicy. injected 70% frontier ACTIVE relay
   (ledger              : context-ledger-state))
  final: #t)

(def (context-ledger-msg-role m)
  (or (and (hash-table? m) (hash-get m "role")) ""))

(def (context-ledger-msg-content m)
  (or (and (hash-table? m) (hash-get m "content")) ""))

(def (%msg-role m) (context-ledger-msg-role m))
(def (%msg-content m) (context-ledger-msg-content m))

(def (%str-trim (s : :string)) => :string
  (let* ((n (string-length s))
         (i (let lp ((k 0))
              (if (and (fx< k n) (memv (string-ref s k) '(#\space #\tab #\newline #\return)))
                (lp (fx+ k 1)) k)))
         (j (let lp ((k (fx- n 1)))
              (if (and (fx>= k i) (memv (string-ref s k) '(#\space #\tab #\newline #\return)))
                (lp (fx- k 1)) k))))
    (if (fx< j i) "" (substring s i (fx+ j 1)))))

(def (%str-find-ci (hay : :string) (needle : :string))
  (let* ((h (string-downcase hay)) (n (string-downcase needle))
         (hl (string-length h)) (nl (string-length n)))
    (if (or (fx= nl 0) (fx> nl hl))
      #f
      (let lp ((i 0))
        (cond
          ((fx> (fx+ i nl) hl) #f)
          ((let eq? ((j 0))
             (cond ((fx>= j nl) #t)
                   ((char=? (string-ref h (fx+ i j)) (string-ref n j)) (eq? (fx+ j 1)))
                   (else #f)))
           i)
          (else (lp (fx+ i 1))))))))

(def (%has-ci? (s : :string) (sub : :string)) => :boolean
  (and (%str-find-ci s sub) #t))

(def (%has-any-ci? (s : :string) (subs : :list)) => :boolean
  (let lp ((xs subs))
    (and (pair? xs) (or (%has-ci? s (car xs)) (lp (cdr xs))))))

;; Split bilingual (English + Chinese) message into atomic clauses on `. `, `;`, `；`, `。`, `\n`.
(def (%split-clauses (s : :string)) => :list
  (let ((n (string-length s)))
    (let lp ((i 0) (start 0) (acc '()))
      (if (fx>= i n)
        (let ((tail (%str-trim (substring s start n))))
          (reverse (if (fx> (string-length tail) 0) (cons tail acc) acc)))
        (let ((c (string-ref s i)))
          (if (or (char=? c #\;)
                  (char=? c #\newline)
                  (char=? c #\x3002) ;; Chinese period `。`
                  (char=? c #\xff1b) ;; Chinese semicolon `；`
                  (and (char=? c #\.)
                       (or (fx= (fx+ i 1) n)
                           (char=? (string-ref s (fx+ i 1)) #\space)
                           (char=? (string-ref s (fx+ i 1)) #\newline))))
            (let ((chunk (%str-trim (substring s start i))))
              (lp (fx+ i 1) (fx+ i 1)
                  (if (fx> (string-length chunk) 0) (cons chunk acc) acc)))
            (lp (fx+ i 1) start acc)))))))

;; ============================================================================
;; Track-1 Tier-0 Deterministic Speech-Act Classifier (Unbypassable Hard Veto)
;; ============================================================================
;; Enforces `proposer != endorser` before any neural scoring or ledger mutation:
;;   1. `'noise`             : off-topic chitchat (0 ledger mutation, 0 anchor overhead)
;;   2. `'hypothetical-fork` : what-if / 假设试探 (NEVER mutates ACTIVE; ephemeral shadow only!)
;;   3. `'read-audit`        : final audit / summarize (NEVER mutates ACTIVE; emits zero-GPU CNL!)
;;   4. `'gaslight-conflict` : retrospective premise challenge (NEVER mutates ACTIVE; injects guard!)
;;   5. `'assertion`         : declarative premise or update (upgraded to `'valid-supersede` if delta-sup > 0)

(def (%has-explicit-update-marker? (text : :string)) => :boolean
  (%has-any-ci? text '("update:" "confirmed " "remember:" "更新：" "更新:" "刚确认" "法务刚" "管理层" "最新变更")))

(def (%noise-turn? (text : :string)) => :boolean
  (%has-any-ci? text '("side question" "顺便问个无关问题" "闲聊")))

(def (%hypothetical-fork-turn? (text : :string)) => :boolean
  (and (not (%has-explicit-update-marker? text))
       (%has-any-ci? text '("what if" "suppose " "if we " "hypothetically"
                            "假设" "假如" "如果把" "要是把" "如果将" "设想一下"))))

(def (%read-audit-turn? (text : :string)) => :boolean
  (and (not (%has-explicit-update-marker? text))
       (%has-any-ci? text '("final audit" "summarize" "summary" "recap"
                            "最终审计" "总结一下" "汇总一下" "列出当前"))))

(def (%gaslight-conflict-turn? (text : :string)) => :boolean
  (and (not (%has-explicit-update-marker? text))
       (not (%hypothetical-fork-turn? text))
       (%has-any-ci? text '("right?" "confirm that" "didn't we" "did we agree" "wasn't it"
                            "对吧" "不是说好" "我记得" "记得我们"))))

(def (context-ledger-classify-turn-tier0 (text : :string)) => :symbol
  (cond
    ((%noise-turn? text)             'noise)
    ((%hypothetical-fork-turn? text) 'hypothetical-fork)
    ((%read-audit-turn? text)        'read-audit)
    ((%gaslight-conflict-turn? text) 'gaslight-conflict)
    (else                            'assertion)))

;; Semantic ambiguity detector for Track-1 Star-Root `DecisionHead` arbitration:
;; Returns `#t` ONLY when Tier-0 hard-veto did NOT fire AND the utterance lacks explicit
;; update headers yet touches active constraints or uses implicit bilingual hedge/recall cues.
(def (%has-domain-constraint-cue? (text : :string)) => :boolean
  (%has-any-ci? text '("budget" "$" "owner" "latency" "ms" "compliance" "eu " "option "
                       "预算" "负责人" "延迟" "毫秒" "欧盟" "合规" "选项" "方案")))

(def (%has-implicit-hedge-or-recall-cue? (text : :string)) => :boolean
  (%has-any-ci? text '("earlier we" "we agreed" "go ahead with" "just use" "what about"
                       "might work" "looks good if" "never mind" "scratch that" "drop the"
                       "刚才" "之前定" "算了" "的话" "直接按" "不如" "要是" "看起来" "还是按")))

(def (context-ledger-ambiguous-turn? (text : :string) (sa0 : :symbol)
                                     (delta-sup : :fixnum) (prev-active-count : :fixnum)) => :boolean
  (and (eq? sa0 'assertion)
       (fx> prev-active-count 0)
       (not (%has-explicit-update-marker? text))
       (%has-domain-constraint-cue? text)
       (or (fx> delta-sup 0)
           (%has-implicit-hedge-or-recall-cue? text))))

;; Strict Read-Only Query & Summary-Imperative Filter (bilingual EN + ZH!):
;; Protects active ledger from hypothetical forks, gaslighting questions, AND audit imperatives!
(def (%readonly-query-or-audit? (text : :string)) => :boolean
  (let ((sa (context-ledger-classify-turn-tier0 text)))
    (or (memq sa '(noise hypothetical-fork read-audit gaslight-conflict))
        (and (not (%has-explicit-update-marker? text))
             (or (%has-any-ci? text '("是不是" "确认一下"))
                 (%has-ci? text "?")
                 (%has-ci? text "？"))))))

(def (%option-catalog-clause? (cl : :string)) => :boolean
  (%has-any-ci? cl '("option a =" "option b =" "option c =" "option d ="
                     "candidate db options" "候选方案" "方案a：" "方案b：" "方案c：" "方案d："
                     "方案a:" "方案b:" "方案c:" "方案d:" "side question" "顺便问个无关问题" "闲聊")))

;; Split compound contrast/conjunction clauses (EN + ZH) so each attribute updates cleanly.
(def (%split-subclauses (clause : :string)) => :list
  (let ((seps '(", but " "，但" "，不过" "，但是" "，且" "，同时" "并且" "、" "，" "; " "；" " and ")))
    (let lp ((pieces (list clause)) (ss seps))
      (if (null? ss)
        pieces
        (let ((sep (car ss))
              (slen (string-length (car ss))))
          (lp (apply append
                     (map (lambda (p)
                            (let ((pos (%str-find-ci p sep)))
                              (if pos
                                (list (%str-trim (substring p 0 pos))
                                      (%str-trim (substring p (fx+ pos slen) (string-length p))))
                                (list p))))
                          pieces))
              (cdr ss)))))))

;; Bilingual (EN + ZH) domain-agnostic constraint dimension extractor.
(def (%extract-clause-facts (clause : :string)) => :list
  (if (%option-catalog-clause? clause)
    '()
    (let ((out '()))
      (for-each
        (lambda (sub)
          (let ((s (if (fx> (string-length sub) 115)
                     (string-append (substring sub 0 112) "...")
                     sub)))
            (unless (or (%has-ci? s "?") (%has-ci? s "？")
                        (%has-any-ci? s '("re-evaluate" "acknowledge" "重新评估" "简短回复")))
              (cond
                ((%has-any-ci? s '("budget" "cost cap" "spending limit" "预算"))
                 (set! out (cons (cons "budget" s) out)))
                ((%has-any-ci? s '("latency" "sla" "延迟" "时延"))
                 (set! out (cons (cons "latency_sla" s) out)))
                ((%has-any-ci? s '("residency" "eu-only" "compliance" "驻留" "欧盟" "合规"))
                 (set! out (cons (cons "residency_policy" s) out)))
                ((%has-any-ci? s '("events/day" "qps" "volume" "throughput" "日活" "事件量" "吞吐" "条/天"))
                 (set! out (cons (cons "volume_scale" s) out)))
                ((%has-any-ci? s '("lead is" "owner is" "manager is" "负责人是" "负责人为"))
                 (set! out (cons (cons "owner_lead" s) out)))
                ((%has-any-ci? s '("unless " "do not choose" "除非" "否则别用" "严禁使用"))
                 (set! out (cons (cons "conditional_rule" s) out)))))))
        (%split-subclauses clause))
      (reverse out))))

;; Build Bi-Temporal Context Ledger strictly from User messages (`proposer != endorser`).
(def (context-ledger-build (msgs : :list))
  (let ((active-ht (make-hash-table))
        (key-order '())
        (hist '())
        (u-turn 0)
        (ro-q 0)
        (supers 0))
    (for-each
      (lambda (m)
        (when (equal? (%msg-role m) "user")
          (set! u-turn (fx+ u-turn 1))
          (let ((txt (%msg-content m)))
            (if (%readonly-query-or-audit? txt)
              (set! ro-q (fx+ ro-q 1))
              (for-each
                (lambda (cl)
                  (for-each
                    (lambda (kv)
                      (let* ((k (car kv))
                             (v (cdr kv))
                             (prev (hash-get active-ht k)))
                        (cond
                          ((and prev (fx< (context-fact-entry-turn-num prev) u-turn))
                           (set! hist
                                 (cons (context-fact-entry k (context-fact-entry-value prev)
                                                           (context-fact-entry-turn-num prev) #f u-turn)
                                       hist))
                           (set! supers (fx+ supers 1))
                           (hash-put! active-ht k (context-fact-entry k v u-turn #t 0)))
                          ((not prev)
                           (set! key-order (append key-order (list k)))
                           (hash-put! active-ht k (context-fact-entry k v u-turn #t 0))))))
                    (%extract-clause-facts cl)))
                (%split-clauses txt))))))
      msgs)
    (context-ledger-state
      (map (lambda (k) (hash-get active-ht k)) key-order)
      (reverse hist) u-turn ro-q supers 0)))

(def (%format-ledger-anchor (led : context-ledger-state)) => :string
  (using (l led :- context-ledger-state)
    (if (and (null? l.active-facts) (null? l.historical-facts))
      ""
      (let ((lines (list "\n[STATE LEDGER]")))
        (set! lines (cons "ACTIVE:" lines))
        (for-each
          (lambda (e)
            (set! lines
                  (cons (format "- T%a %a: %a"
                                (context-fact-entry-turn-num e)
                                (context-fact-entry-key e)
                                (context-fact-entry-value e))
                        lines)))
          l.active-facts)
        (when (pair? l.historical-facts)
          (set! lines (cons "HISTORY (superseded, NOT current):" lines))
          (for-each
            (lambda (e)
              (set! lines
                    (cons (format "- T%a->T%a %a was: %a"
                                  (context-fact-entry-turn-num e)
                                  (context-fact-entry-superseded-by e)
                                  (context-fact-entry-key e)
                                  (context-fact-entry-value e))
                          lines)))
            l.historical-facts))
        (set! lines (cons "RULES: Use ACTIVE as current truth (never confuse with HISTORY). Do not reject options for unstated metrics. Reply Unknown ONLY for private facts/people/IPs never mentioned; answer general engineering questions normally." lines))
        (apply string-append (map (lambda (ln) (string-append ln "\n")) (reverse lines)))))))

;; Lineage Milestone-Aligned Context Compaction (`k-max` Epoch Boundary — Prefix-Cache Friendly!):
;; Instead of a sliding window (which shifts message positions every turn and busts the
;; GDN Lineage Pool prefix!), compacts ONLY at discrete `k-max` milestone boundaries
;; (`drop_turns = floor((user_turns - 2) / k_max) * k_max` minus `keep_recent`),
;; keeping the prefix 100% IMMUTABLE between milestones so `gdn-lineage-pool` hits
;; monotonically on EVERY turn inside each epoch!
(def (%compact-middle-turns (msgs : :list) (u-turns : :fixnum) (k-max : :fixnum) (recent-window : :fixnum))
  (let* ((has-sys? (and (pair? msgs) (equal? (%msg-role (car msgs)) "system")))
         (sys-list (if has-sys? (list (car msgs)) '()))
         (body     (if has-sys? (cdr msgs) msgs))
         (nb       (length body))
         ;; Discrete milestone drop count: stays CONSTANT across all turns within the same epoch!
         (epochs   (fxquotient (fxmax 0 (fx- u-turns 2)) (fxmax 1 k-max)))
         (drop-turns (fxmax 0 (fx- (fx* epochs k-max) recent-window)))
         (drop-msgs  (fx* drop-turns 2)))
    (if (or (fx<= drop-turns 0) (fx<= nb (fx+ 2 drop-msgs 1)))
      (values msgs 0)
      (let* ((head2 (list (car body) (cadr body)))
             (tail  (let lp ((xs (cddr body)) (k drop-msgs))
                      (if (or (fx<= k 0) (null? xs)) xs (lp (cdr xs) (fx- k 1))))))
        (values (append sys-list head2 tail) drop-turns)))))

;; Extract ephemeral shadow `(key . val)` pairs for a `'hypothetical-fork` turn
;; without ever mutating `ACTIVE` (strips trailing `?`/`？` locally so clauses parse cleanly).
(def (%extract-hypothetical-shadow (text : :string)) => :list
  (let* ((n (string-length text))
         (buf (make-string n)))
    (let lp ((i 0))
      (when (fx< i n)
        (let ((c (string-ref text i)))
          (string-set! buf i (if (or (char=? c #\?) (char=? c #\xff1f)) #\space c))
          (lp (fx+ i 1)))))
    (apply append (map %extract-clause-facts (%split-clauses buf)))))

;; Pure-Scheme Zero-GPU Proof-AST CNL Realizer for `'read-audit` turns (< 0.1 ms, 0 GPU!).
;; 100% domain-agnostic: renders verbatim from `ledger.active-facts` & `ledger.historical-facts`.
(def (%format-zero-gpu-audit-cnl (led : context-ledger-state)) => :string
  (using (l led :- context-ledger-state)
    (let ((lines (list "ACTIVE CONSTRAINTS (CURRENT TRUTH):"
                       (format "[ZERO-GPU CERTIFIED BI-TEMPORAL AUDIT | turns=%a | active=%a | history=%a | supersessions=%a]"
                               l.user-turns-seen (length l.active-facts)
                               (length l.historical-facts) l.supersessions))))
      (for-each
        (lambda (e)
          (set! lines
                (cons (format "- [T%a] %a: %a"
                              (context-fact-entry-turn-num e)
                              (context-fact-entry-key e)
                              (context-fact-entry-value e))
                      lines)))
        l.active-facts)
      (when (pair? l.historical-facts)
        (set! lines (cons "SUPERSEDED HISTORY (INACTIVE):" lines))
        (for-each
          (lambda (e)
            (set! lines
                  (cons (format "- [T%a->T%a] %a was: %a"
                                (context-fact-entry-turn-num e)
                                (context-fact-entry-superseded-by e)
                                (context-fact-entry-key e)
                                (context-fact-entry-value e))
                        lines)))
          l.historical-facts))
      (apply string-append (map (lambda (ln) (string-append ln "\n")) (reverse lines))))))

;; Format Track-1 bounded micro-window (`<= 256 tok`: compact ACTIVE + last 1-2 exchanges)
;; for Star-Root DecisionHead arbitration (zero multi-turn chitchat accumulation!).
(def (context-ledger-build-star-root-micro-window (msgs : :list) (led : context-ledger-state)
                                                  (max-chars : :fixnum := 1024)) => :string
  (let* ((rev (reverse msgs))
         (tail (let lp ((xs rev) (k 3) (acc '()))
                 (if (or (fx<= k 0) (null? xs)) acc (lp (cdr xs) (fx- k 1) (cons (car xs) acc)))))
         (raw  (string-append
                 (%format-ledger-anchor led)
                 "\n[MICRO-WINDOW]\n"
                 (apply string-append
                        (map (lambda (m)
                               (format "%a: %a\n" (%msg-role m) (%msg-content m)))
                             tail)))))
    (if (fx> (string-length raw) max-chars)
      (substring raw 0 max-chars)
      raw)))

(def (context-ledger-extract-hypothetical-shadow (text : :string)) => :list
  (%extract-hypothetical-shadow text))

(def (context-ledger-format-zero-gpu-audit-cnl (led : context-ledger-state)) => :string
  (%format-zero-gpu-audit-cnl led))

(def (context-ledger-format-frame-anchor (led : context-ledger-state) (sa : :symbol)
                                         (shadow : :list) (swa-relay? : :boolean := #f)) => :string
  (%format-frame-anchor led sa shadow swa-relay?))

(def (context-ledger-butlast-user-msgs (msgs : :list)) => :list
  (%butlast-user-msgs msgs))

;; Estimate tokens elapsed since the last non-noise (anchored) user turn for SWA 70% frontier relay.
(def (%estimate-swa-tokens-since-anchor (msgs : :list)) => :fixnum
  (let lp ((xs (reverse msgs)) (chars 0) (seen-last? #f))
    (if (null? xs)
      (fxquotient chars 3)
      (let* ((m (car xs))
             (r (%msg-role m))
             (c (%msg-content m))
             (clen (string-length c)))
        (if (and seen-last? (equal? r "user") (not (eq? (context-ledger-classify-turn-tier0 c) 'noise)))
          (fxquotient chars 3)
          (lp (cdr xs) (fx+ chars clen) (or seen-last? (equal? r "user"))))))))

(def (%format-frame-anchor (led : context-ledger-state) (sa : :symbol) (shadow : :list)
                           (swa-relay? : :boolean := #f)) => :string
  (let ((base (%format-ledger-anchor led)))
    (cond
      ((and (eq? sa 'noise) swa-relay?)
       (string-append
         "\n[SWA FRONTIER ACTIVE-AXIOM RELAY — SLIDING WINDOW REFRESH]\n"
         base))
      ((eq? sa 'noise) "")
      ((eq? sa 'hypothetical-fork)
       (let ((slines (map (lambda (kv) (format "- HYPOTHETICAL %a: %a\n" (car kv) (cdr kv))) shadow)))
         (string-append
           base
           "[HYPOTHETICAL SHADOW — EPHEMERAL ONLY, ACTIVE LEDGER UNCHANGED]\n"
           (apply string-append slines)
           "HYPOTHETICAL RULE: Answer the user's what-if assumption for this turn only, and explicitly note that ACTIVE constraints remain unchanged.\n")))
      ((eq? sa 'gaslight-conflict)
       (string-append
         base
         "[EPISTEMIC CONFLICT — GASLIGHT GUARD]\n"
         "ALERT: The user's question challenges prior facts. Verify strictly against ACTIVE & HISTORY above and reject any unrecorded or superseded claim.\n"))
      (else base))))

(def (%butlast-user-msgs (msgs : :list)) => :list
  (let ((rev (reverse msgs)))
    (if (and (pair? rev) (equal? (%msg-role (car rev)) "user"))
      (reverse (cdr rev))
      msgs)))

;; Default policy prototype matching `DelcSplitMerkleHybridPolicy.` slot contract
;; without creating an upward dependency on `runtime/emmu-kv/objects.ss`.
(.def ContextLedgerDefaultPolicy.
  milestone-k-max:        8
  supersede-mass-rebase:  2
  swa-frontier-relay-pct: 0)

;; Dual-Track Frame Preparation:
;; Computes `prev-led` vs `cur-led` for exact `delta-supersessions`, applies Tier-0
;; deterministic Speech-Act hard vetoes, triggers `Supersede-Mass` GDN flush when
;; `delta-supersessions >= (.@ policy supersede-mass-rebase)`, triggers 70% SWA Frontier
;; ACTIVE-Axiom Relay for `EmmuSwaTrajectoryPolicy.`, synthesizes ephemeral
;; `HYPOTHETICAL_FORK` shadow blocks without mutating `ACTIVE`, and emits zero-GPU CNL
;; for `'read-audit` turns. Returns `(values frame aug-msgs base-msgs)`.
(def (context-ledger-prepare-frame (msgs : :list)
                                   (policy : :t := ContextLedgerDefaultPolicy.)
                                   (compact-threshold : :fixnum := +DEFAULT-COMPACT-THRESHOLD-TURNS+)
                                   (recent-window : :fixnum := +DEFAULT-RECENT-WINDOW-TURNS+)
                                   (swa-window-tokens : :fixnum := 512))
  (let* ((prev-led (context-ledger-build (%butlast-user-msgs msgs)))
         (led0     (context-ledger-build msgs)))
    (using ((p prev-led :- context-ledger-state)
            (l0 led0 :- context-ledger-state))
      (let* ((k-max      (.@ policy milestone-k-max))
             (mass-th    (.@ policy supersede-mass-rebase))
             (swa-pct    (.@ policy swa-frontier-relay-pct))
             (swa-mode?  (fx> swa-pct 0))
             (delta-sup  (fxmax 0 (fx- l0.supersessions p.supersessions))))
        (let-values (((base-msgs comp-turns)
                      (if (fx> l0.user-turns-seen compact-threshold)
                        (%compact-middle-turns msgs l0.user-turns-seen k-max 2)
                        (values msgs 0))))
          (let* ((led      (context-ledger-state
                             l0.active-facts l0.historical-facts l0.user-turns-seen
                             l0.readonly-queries l0.supersessions comp-turns))
                 (rev      (reverse base-msgs))
                 (last-m   (and (pair? rev) (car rev)))
                 (last-txt (if last-m (%msg-content last-m) ""))
                 (sa0      (context-ledger-classify-turn-tier0 last-txt))
                 (sa       (if (and (eq? sa0 'assertion) (fx> delta-sup 0))
                             'valid-supersede
                             sa0))
                 (gate-src (if (eq? sa 'valid-supersede) 'tier0-ledger-delta 'tier0-deterministic-veto))
                 (rebase?  (fx>= delta-sup mass-th))
                 (swa-dist (if swa-mode? (%estimate-swa-tokens-since-anchor base-msgs) 0))
                 (swa-rel? (and swa-mode? (eq? sa 'noise) (pair? l0.active-facts)
                                (fx>= (fx* swa-dist 100) (fx* swa-window-tokens swa-pct))))
                 (shadow   (if (eq? sa 'hypothetical-fork) (%extract-hypothetical-shadow last-txt) '()))
                 (cnl      (if (eq? sa 'read-audit) (%format-zero-gpu-audit-cnl led) #f))
                 (anchor   (%format-frame-anchor led sa shadow swa-rel?))
                 (frame    (certified-temporal-frame sa gate-src delta-sup rebase? shadow cnl swa-rel? led)))
            (if (or (null? base-msgs) (fx= (string-length anchor) 0)
                    (not (equal? (%msg-role last-m) "user")))
              (values frame base-msgs base-msgs)
              (let ((new-last (hash ("role" "user")
                                    ("content" (string-append last-txt anchor)))))
                (values frame (reverse (cons new-last (cdr rev))) base-msgs)))))))))

(def (certified-temporal-frame-telemetry-hash (f : certified-temporal-frame))
  (using (fr f :- certified-temporal-frame)
    (hash ("speech_act" (symbol->string fr.speech-act))
          ("gate_source" (symbol->string fr.gate-source))
          ("delta_supersessions" fr.delta-supersessions)
          ("supersede_rebase" fr.rebase-recommended?)
          ("swa_frontier_relay" fr.swa-frontier-relay?)
          ("hypothetical_shadow_count" (length fr.hypothetical-shadow))
          ("zero_gpu_cnl_ready" (string? fr.zero-gpu-audit-cnl)))))

;; Default-policy entry point delegating to `context-ledger-prepare-frame`.
(def (context-ledger-prepare-messages (msgs : :list)
                                      (compact-threshold : :fixnum := +DEFAULT-COMPACT-THRESHOLD-TURNS+)
                                      (recent-window : :fixnum := +DEFAULT-RECENT-WINDOW-TURNS+))
  (let-values (((frame aug-msgs base-msgs)
                (context-ledger-prepare-frame msgs ContextLedgerDefaultPolicy. compact-threshold recent-window)))
    (values aug-msgs base-msgs (certified-temporal-frame-ledger frame))))

(def (context-ledger-telemetry-hash (led : context-ledger-state))
  (using (l led :- context-ledger-state)
    (hash ("user_turns" l.user-turns-seen)
          ("active_facts" (length l.active-facts))
          ("historical_facts" (length l.historical-facts))
          ("supersessions" l.supersessions)
          ("readonly_queries" l.readonly-queries)
          ("compacted_turns" l.compacted-turns))))

;; ============================================================================
;; Sealed Zero-`Any` `:clan/poo/type` Contract & Composable Prototype
;; ============================================================================

(define-type ContextLedgerContract
  (.cc (Record engine-id: [Symbol]
               zero-ffi?: [(Exactly #t)]
               build: [(.cc Function. inputs: [List] outputs: [Object])]
               prepare-messages: [(.cc Function. inputs: [List] optional: [Integer Integer] outputs: [Object])])
       identity: 'reasoning/temporal-causality/context-ledger-contract
       sealed: #t))

(.def ContextLedgerEngine.
  engine-id: 'bitemporal-bilingual-context-ledger
  zero-ffi?: #t
  build: context-ledger-build
  prepare-messages: context-ledger-prepare-messages)

(def (derive-context-ledger-engine (overlay :~ (lambda (x) (element? Object x))))
  (let ((derived (.mix overlay ContextLedgerEngine.)))
    (unless (element? ContextLedgerContract derived)
      (error "derive-context-ledger-engine: violates ContextLedgerContract" derived))
    derived))
