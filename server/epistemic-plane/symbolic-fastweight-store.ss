;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/epistemic-plane/symbolic-fastweight-store
;;; Feature:   Homoiconic Pure-Scheme Online Symbolic Fast-Weights Compiler,
;;;            Curry-Howard Verified Linear Pattern Unifier, Two-Sample
;;;            Isomorphic Anti-Unifier, and SEV/MCDE-Anchored Lock-Free Store.
;;;
;;; Strictly ZERO C/FFI imports, ZERO `Any`, ZERO `ObjectContract.`.

(import :std/interface
        :std/sync/atomic
        :std/sync/mutex-guard
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/algorithms/self-evolving-verifier
        :tao3k/kontinuum/std/algorithms/margin-certified-depth-exit
        "mcone-hole-mop.ss"
        "bitplane-fastweight-mop.ss")

(export
  ;; 1. Homoiconic Pattern Compiler, Unifier, Instantiator & Two-Sample Anti-Unifier
  compile-fastweight-pattern
  unify-prompt-with-rule
  instantiate-fastweight-template
  count-template-residual-holes
  anti-unify-prompt-pair

  ;; 2. Live SEV + MCDE Backed Lock-Free Fast-Weight Store
  (struct-out live-symbolic-fastweight-store)
  make-live-symbolic-fastweight-store-iface
  fastweight-store-sev
  fastweight-store-mcde
  fastweight-store-dred-epoch
  fastweight-store-invalidated-cone-mask)

;; ============================================================================
;; 1. Homoiconic Pattern Compiler, Linear Unifier & Two-Sample Anti-Unifier
;; ============================================================================

(def (%str-find-from (hay : :string) (needle : :string) (start : :fixnum)) => :fixnum
  (let ((hlen (string-length hay))
        (nlen (string-length needle)))
    (cond
      ((fx= nlen 0) start)
      ((fx> (fx+ start nlen) hlen) -1)
      (else
       (let lp ((i start))
         (cond
           ((fx> (fx+ i nlen) hlen) -1)
           ((let cmp ((j 0))
              (cond
                ((fx>= j nlen) #t)
                ((char=? (string-ref hay (fx+ i j)) (string-ref needle j))
                 (cmp (fx+ j 1)))
                (else #f)))
            i)
           (else (lp (fx+ i 1)))))))))

(def (%parse-var-spec (spec : :string)) => fastweight-pattern-slot
  (let ((colon (%str-find-from spec ":" 0)))
    (if (fx< colon 0)
      (make-fastweight-pattern-slot (string->symbol spec) 'ident)
      (make-fastweight-pattern-slot
        (string->symbol (substring spec 0 colon))
        (string->symbol (substring spec (fx+ colon 1) (string-length spec)))))))

;; Compiles `"rename {{VAR:src:ident}} to {{VAR:dst:ident}} in {{VAR:p:path}}"`
;; into `(values literals-list slots-list)`.
(def (compile-fastweight-pattern (pattern-str : :string))
  (let ((plen (string-length pattern-str)))
    (let lp ((pos 0) (lits-rev '()) (slots-rev '()))
      (let ((open (%str-find-from pattern-str "{{VAR:" pos)))
        (if (fx< open 0)
          (values (reverse (cons (substring pattern-str pos plen) lits-rev))
                  (reverse slots-rev))
          (let ((close (%str-find-from pattern-str "}}" (fx+ open 6))))
            (if (fx< close 0)
              (values (reverse (cons (substring pattern-str pos plen) lits-rev))
                      (reverse slots-rev))
              (let ((lit  (substring pattern-str pos open))
                    (slot (%parse-var-spec (substring pattern-str (fx+ open 6) close))))
                (lp (fx+ close 2) (cons lit lits-rev) (cons slot slots-rev))))))))))

(def (count-template-residual-holes (tpl : :string)) => :fixnum
  (let lp ((pos 0) (cnt 0))
    (let ((open (%str-find-from tpl "{{HOLE:" pos)))
      (if (fx< open 0)
        cnt
        (let ((close (%str-find-from tpl "}}" (fx+ open 7))))
          (if (fx< close 0)
            cnt
            (lp (fx+ close 2) (fx+ cnt 1))))))))

(def (%string-starts-at? (s : :string) (sub : :string) (pos : :fixnum)) => :boolean
  (let ((slen (string-length s))
        (sublen (string-length sub)))
    (and (fx<= (fx+ pos sublen) slen)
         (let lp ((i 0))
           (cond
             ((fx>= i sublen) #t)
             ((char=? (string-ref s (fx+ pos i)) (string-ref sub i)) (lp (fx+ i 1)))
             (else #f))))))

(def (%path-char? (c : :char)) => :boolean
  (or (and (char>=? c #\a) (char<=? c #\z))
      (and (char>=? c #\A) (char<=? c #\Z))
      (and (char>=? c #\0) (char<=? c #\9))
      (char=? c #\_) (char=? c #\-) (char=? c #\.) (char=? c #\/)))

(def %fw-ident-hspec (make-typed-hole-spec 0 "fw-slot" 'identifier 0 1 0 32 #f #f ""))
(def %fw-sexp-hspec  (make-typed-hole-spec 0 "fw-slot" 'sexp-body 0 1 0 64 #f #f ""))
(def %fw-json-hspec  (make-typed-hole-spec 0 "fw-slot" 'json-value 0 1 0 64 #f #f ""))

(def (%verify-fastweight-slot-contract (ckind : :symbol) (val : :string)) => :boolean
  (let ((n (string-length val)))
    (if (fx<= n 0)
      #f
      (case ckind
        ((ident identifier)
         (verify-hole-type-contract-fast MConeCodingEditRegime. %fw-ident-hspec val))
        ((path)
         (:- (let lp ((i 0))
               (if (fx>= i n) #t (and (%path-char? (string-ref val i)) (lp (fx+ i 1)))))
             :boolean))
        ((json-value json-kv)
         (verify-hole-type-contract-fast MConeCodingEditRegime. %fw-json-hspec val))
        ((sexp-body expr)
         (verify-hole-type-contract-fast MConeCodingEditRegime. %fw-sexp-hspec val))
        (else #t)))))

;; Linear O(N) unifier: extracts variable bindings AND validates every binding
;; against Curry-Howard `verify-hole-type-contract-fast` (True-SMP lock-free!).
(def (unify-prompt-with-rule (prompt-str : :string)
                             (rule : symbolic-fast-weight-rule)
                             (_engine MConeHoleEngine.))
  (let ((lits  (symbolic-fast-weight-rule-literals rule))
        (slots (symbolic-fast-weight-rule-slots rule))
        (plen  (string-length prompt-str)))
    (if (or (null? lits)
            (not (%string-starts-at? prompt-str (:- (car lits) :string) 0)))
      #f
      (let lp ((pos (string-length (:- (car lits) :string)))
               (rem-lits (cdr lits))
               (rem-slots slots)
               (binds-rev '()))
        (cond
          ((null? rem-slots)
           (if (fx= pos plen) (reverse binds-rev) #f))
          ((null? rem-lits) #f)
          (else
           (let* ((slot     (:- (car rem-slots) fastweight-pattern-slot))
                  (next-lit (:- (car rem-lits) :string))
                  (next-len (string-length next-lit)))
             (if (and (fx= next-len 0) (null? (cdr rem-slots)))
               (let ((val (substring prompt-str pos plen)))
                 (if (%verify-fastweight-slot-contract
                       (fastweight-pattern-slot-contract-kind slot) val)
                   (reverse (cons (cons (fastweight-pattern-slot-var-name slot) val) binds-rev))
                   #f))
               (let ((found (%str-find-from prompt-str next-lit pos)))
                 (if (fx< found 0)
                   #f
                   (let ((val (substring prompt-str pos found)))
                     (if (%verify-fastweight-slot-contract
                           (fastweight-pattern-slot-contract-kind slot) val)
                       (lp (fx+ found next-len)
                           (cdr rem-lits)
                           (cdr rem-slots)
                           (cons (cons (fastweight-pattern-slot-var-name slot) val) binds-rev))
                       #f))))))))))))

;; Substitutes all `{{BIND:var}}` occurrences in `tpl` using `bindings`.
(def (instantiate-fastweight-template (tpl : :string) (bindings : :list)) => :string
  (let ((tlen (string-length tpl)))
    (let lp ((pos 0) (chunks-rev '()))
      (let ((open (%str-find-from tpl "{{BIND:" pos)))
        (if (fx< open 0)
          (apply string-append (reverse (cons (substring tpl pos tlen) chunks-rev)))
          (let ((close (%str-find-from tpl "}}" (fx+ open 7))))
            (if (fx< close 0)
              (apply string-append (reverse (cons (substring tpl pos tlen) chunks-rev)))
              (let* ((vname (string->symbol (substring tpl (fx+ open 7) close)))
                     (pair  (assq vname bindings))
                     (val   (if pair (:- (cdr pair) :string) ""))
                     (pre   (substring tpl pos open)))
                (lp (fx+ close 2) (cons val (cons pre chunks-rev)))))))))))

(def (%split-words (s : :string)) => :list
  (let ((n (string-length s)))
    (let lp ((i 0) (acc '()))
      (cond
        ((fx>= i n) (reverse acc))
        ((char=? (string-ref s i) #\space) (lp (fx+ i 1) acc))
        (else
         (let scan ((j i))
           (if (and (fx< j n) (not (char=? (string-ref s j) #\space)))
             (scan (fx+ j 1))
             (lp j (cons (substring s i j) acc)))))))))

(def (%infer-token-contract (w1 : :string) (w2 : :string)) => :symbol
  (cond
    ((and (%verify-fastweight-slot-contract 'ident w1)
          (%verify-fastweight-slot-contract 'ident w2))
     'ident)
    ((and (%verify-fastweight-slot-contract 'path w1)
          (%verify-fastweight-slot-contract 'path w2))
     'path)
    (else 'expr)))

(def (%replace-all-substr (hay : :string) (needle : :string) (repl : :string)) => :string
  (let ((hlen (string-length hay))
        (nlen (string-length needle)))
    (if (fx= nlen 0)
      hay
      (let lp ((pos 0) (acc '()))
        (let ((found (%str-find-from hay needle pos)))
          (if (fx< found 0)
            (apply string-append (reverse (cons (substring hay pos hlen) acc)))
            (lp (fx+ found nlen)
                (cons repl (cons (substring hay pos found) acc)))))))))

;; Automatic Homoiconic Two-Sample Anti-Unifier:
;; Given two isomorphic `(prompt, output)` observations of equal word arity,
;; synthesizes a parameterized `symbolic-fast-weight-rule` with typed slots!
(def (anti-unify-prompt-pair (rule-id : :string) (regime-sym : :symbol)
                             (p1 : :string) (o1 : :string)
                             (p2 : :string) (o2 : :string)
                             (sev-state-id : :fixnum) (dred-epoch : :fixnum)
                             (cone-mask : :fixnum))
  (let ((ws1 (%split-words p1))
        (ws2 (%split-words p2)))
    (if (or (null? ws1) (not (fx= (length ws1) (length ws2))))
      #f
      (let lp ((a ws1) (b ws2) (idx 0) (pat-parts '()) (tpl1 o1) (tpl2 o2) (n-vars 0))
        (if (null? a)
          (if (and (fx> n-vars 0) (string=? tpl1 tpl2))
            (let* ((pat-str (let join ((xs (reverse pat-parts)) (acc ""))
                              (cond
                                ((null? xs) acc)
                                ((string=? acc "") (join (cdr xs) (:- (car xs) :string)))
                                (else (join (cdr xs) (string-append acc " " (:- (car xs) :string))))))))
              (let-values (((lits slots) (compile-fastweight-pattern pat-str)))
                (make-symbolic-fast-weight-rule
                  rule-id regime-sym lits slots tpl1
                  sev-state-id 1 2 dred-epoch cone-mask
                  (count-template-residual-holes tpl1)
                  (make-atomic-fxbox 0))))
            #f)
          (let ((w1 (:- (car a) :string))
                (w2 (:- (car b) :string)))
            (if (string=? w1 w2)
              (lp (cdr a) (cdr b) (fx+ idx 1) (cons w1 pat-parts) tpl1 tpl2 n-vars)
              (let* ((vname (string-append "v" (number->string n-vars)))
                     (ckind (%infer-token-contract w1 w2))
                     (vtok  (string-append "{{VAR:" vname ":" (symbol->string ckind) "}}"))
                     (btok  (string-append "{{BIND:" vname "}}")))
                (lp (cdr a) (cdr b) (fx+ idx 1)
                    (cons vtok pat-parts)
                    (%replace-all-substr tpl1 w1 btok)
                    (%replace-all-substr tpl2 w2 btok)
                    (fx+ n-vars 1))))))))))

;; ============================================================================
;; 2. Live Certified Online Symbolic Fast-Weight Store (SEV + MCDE Backed)
;; ============================================================================

(defstruct live-symbolic-fastweight-store
  ((sev              : sev-store)
   (mcde             : mcde-store)
   (rules-box        : :t)     ;; atomic-box of immutable vector of symbolic-fast-weight-rule (wait-free acquire/release!)
   (dred-epoch-box   : :t)     ;; atomic-fxbox
   (inv-cone-box     : :t)     ;; atomic-fxbox
   (next-state-box   : :t)     ;; atomic-fxbox for SEV state allocation
   (write-mu         : :t))
  final: #t)

(def (fastweight-store-sev (st : live-symbolic-fastweight-store)) => sev-store
  (live-symbolic-fastweight-store-sev st))

(def (fastweight-store-mcde (st : live-symbolic-fastweight-store)) => mcde-store
  (live-symbolic-fastweight-store-mcde st))

(def (fastweight-store-dred-epoch (st : live-symbolic-fastweight-store)) => :fixnum
  (atomic-fxbox-ref (live-symbolic-fastweight-store-dred-epoch-box st) (memory-order acquire)))

(def (fastweight-store-invalidated-cone-mask (st : live-symbolic-fastweight-store)) => :fixnum
  (atomic-fxbox-ref (live-symbolic-fastweight-store-inv-cone-box st) (memory-order acquire)))

(implement SymbolicFastWeightStoreIface live-symbolic-fastweight-store
  (match-prompt
    (lambda (self prompt-str regime-sym cur-epoch inv-cone-mask)
      (using (st self :- live-symbolic-fastweight-store)
        (let* ((ps  (:- prompt-str :string))
               (rs  (:- regime-sym :symbol))
               (cep (:- cur-epoch :fixnum))
               (icm (:- inv-cone-mask :fixnum))
               (vec (:- (atomic-box-ref st.rules-box (memory-order acquire)) :vector))
               (n   (vector-length vec)))
          (let lp ((i 0))
            (if (fx>= i n)
              (begin
                (telemetry-sink-record-slot! default-wave-f-mop-telemetry-sink 5 1)
                #f)
              (let ((rule (:- (vector-ref vec i) symbolic-fast-weight-rule)))
                (if (and (or (eq? rs 'any)
                             (eq? (symbolic-fast-weight-rule-regime-sym rule) rs))
                         (admit-symbolic-fastweight-rule?-fast
                           BitPlaneFastWeightEngine. SymbolicFastWeightRegime.
                           rule cep icm st.sev))
                  (let ((binds (unify-prompt-with-rule ps rule BitPlaneFastWeightEngine.)))
                    (if binds
                      (let* ((inst (instantiate-fastweight-template
                                     (symbolic-fast-weight-rule-template-body rule) binds))
                             (rh   (count-template-residual-holes inst)))
                        (atomic-fxbox-fetch-add!
                          (symbolic-fast-weight-rule-hits-box rule) 1 (memory-order relaxed))
                        (telemetry-sink-record-slot! default-wave-f-mop-telemetry-sink 4 1)
                        (make-fastweight-match-result rule binds inst rh))
                      (lp (fx+ i 1))))
                  (lp (fx+ i 1))))))))))
  (distill-rule!
    (lambda (self rule-in proposer-in endorser-in root-valid-in)
      (using (st self :- live-symbolic-fastweight-store)
        (let ((rule        (:- rule-in symbolic-fast-weight-rule))
              (proposer-id (:- proposer-in :fixnum))
              (endorser-id (:- endorser-in :fixnum))
              (root-valid? (and root-valid-in #t)))
          (cond
            ((fx= proposer-id endorser-id)
             (telemetry-sink-record-slot! default-wave-f-mop-telemetry-sink 7 1)
             (cons #f 'rejected-self-endorsed))
            ((not root-valid?)
             (telemetry-sink-record-slot! default-wave-f-mop-telemetry-sink 7 1)
             (cons #f 'rejected-root-invalid))
            ((fx<= (symbolic-fast-weight-rule-cone-mask rule) 0)
             (telemetry-sink-record-slot! default-wave-f-mop-telemetry-sink 7 1)
             (cons #f 'rejected-empty-cone))
            (else
             (with-owned-mutex-wait st.write-mu
               (let* ((sid (let ((raw (symbolic-fast-weight-rule-sev-state-id rule)))
                             (if (and (fx>= raw 0) (fx< raw +SEV-DEFAULT-STATE-CAP+))
                               raw
                               (fxmodulo (atomic-fxbox-fetch-add! st.next-state-box 1 (memory-order relaxed))
                                         +SEV-DEFAULT-STATE-CAP+))))
                      (_   (sev-seed-root-state! st.sev sid))
                      (res (sev-compose-tactic-state! st.sev sid #t proposer-id endorser-id)))
                 (if (and (memq res '(admitted admitted-sound already-covered))
                          (sev-refines-root-all-fast? st.sev))
                   (let* ((ep (fastweight-store-dred-epoch st))
                          (certified
                           (make-symbolic-fast-weight-rule
                             (symbolic-fast-weight-rule-rule-id rule)
                             (symbolic-fast-weight-rule-regime-sym rule)
                             (symbolic-fast-weight-rule-literals rule)
                             (symbolic-fast-weight-rule-slots rule)
                             (symbolic-fast-weight-rule-template-body rule)
                             sid proposer-id endorser-id ep
                             (symbolic-fast-weight-rule-cone-mask rule)
                             (symbolic-fast-weight-rule-residual-holes rule)
                             (symbolic-fast-weight-rule-hits-box rule)))
                          (old-v (:- (atomic-box-ref st.rules-box (memory-order acquire)) :vector))
                          (n     (vector-length old-v))
                          (new-v (make-vector (fx+ n 1) certified)))
                     (let cp ((i 0))
                       (when (fx< i n)
                         (vector-set! new-v i (vector-ref old-v i))
                         (cp (fx+ i 1))))
                     (vector-set! new-v n certified)
                     (atomic-box-set! st.rules-box new-v (memory-order release))
                     (telemetry-sink-record-slot! default-wave-f-mop-telemetry-sink 6 1)
                     (cons #t 'admitted))
                   (begin
                     (telemetry-sink-record-slot! default-wave-f-mop-telemetry-sink 7 1)
                     (cons #f (if (symbol? res) res 'rejected-sev-refinement))))))))))))
  (invalidate-cone!
    (lambda (self new-ep-in cone-in)
      (using (st self :- live-symbolic-fastweight-store)
        (let ((new-epoch (:- new-ep-in :fixnum))
              (cone-mask (:- cone-in :fixnum)))
          (atomic-fxbox-set! st.dred-epoch-box new-epoch (memory-order release))
          ;; Atomic CAS-OR loop: guarantees zero lost invalidation bits under concurrent Actors.
          (let cas-lp ()
            (let* ((prev (atomic-fxbox-ref st.inv-cone-box (memory-order acquire)))
                   (next (fxior prev cone-mask)))
              (unless (fx= (atomic-fxbox-compare-and-swap!
                             st.inv-cone-box prev next (memory-order acquire-release))
                           prev)
                (cas-lp))))
          (let* ((vec (:- (atomic-box-ref st.rules-box (memory-order acquire)) :vector))
                 (n   (vector-length vec)))
            (:- (let lp ((i 0) (inv 0))
                  (if (fx>= i n)
                    inv
                    (let ((r (:- (vector-ref vec i) symbolic-fast-weight-rule)))
                      (lp (fx+ i 1)
                          (if (or (not (fx= (symbolic-fast-weight-rule-dred-epoch r) new-epoch))
                                  (not (fx= (fxand (symbolic-fast-weight-rule-cone-mask r) cone-mask) 0)))
                            (fx+ inv 1)
                            inv)))))
                :fixnum))))))
  (rule-count
    (lambda (self)
      (using (st self :- live-symbolic-fastweight-store)
        (vector-length (:- (atomic-box-ref st.rules-box (memory-order acquire)) :vector))))))

(def (make-live-symbolic-fastweight-store-iface (sev :? sev-store := #f)
                                                (mcde :? mcde-store := #f))
  (let* ((s  (or sev (sev-store-create)))
         (m  (or mcde (mcde-store-create 32 16 50 45 65536)))
         (raw (make-live-symbolic-fastweight-store
                s m (make-atomic-box (vector)) (make-atomic-fxbox 1) (make-atomic-fxbox 0)
                (make-atomic-fxbox 1) (make-mutex 'live-fw-store))))
    (values (SymbolicFastWeightStoreIface raw) raw)))
