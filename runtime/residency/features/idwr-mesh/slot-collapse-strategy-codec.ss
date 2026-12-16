;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/idwr-mesh/slot-collapse-strategy-codec
;;; Feature:   Pure CPU Wire Strategy Codecs for Tier 1/2/3 Closed-Set,
;;;            Hole-DAG, and Standard `response_format` Collapse Strategies.
;;;            Decoupled from `:gerbil-parser` and Yuanxu `(json-schema)` so
;;;            Worker boot avoids eagerly `dlopen()`-ing 250 parser `.o1`
;;;            modules until a structured `response_format` request arrives.
;;;
;;; Strictly ZERO GPU/Metal, ZERO `gerbil-parser`, ZERO C/FFI, ZERO raw boxes.

(import (only-in :tao3k/kontinuum/std/algorithms/epistemic-collapse-continuum-policy
                 +ecc-max-closed-options+
                 ecc-hole-dag-partition-valid?)
        (only-in :tao3k/kontinuum/std/algorithms/depth-exit-waterfill-continuum-policy
                 +dewc-default-tail-lip-milli+))

(export
  slot-dfa-strategy?
  slot-dfa-encode-strategy
  slot-dfa-parse-strategy
  slot-collapse-strategy?
  slot-collapse-encode-nodecode-strategy
  slot-collapse-encode-nodecode-depth-strategy
  slot-collapse-parse-hole-template
  slot-collapse-encode-holedag-strategy)

(def +unit-sep-char+   (integer->char 31))
(def +record-sep-char+ (integer->char 30))

(def (%str-prefix? (pfx : :string) (s : :string)) => :boolean
  (let ((np (string-length pfx)) (ns (string-length s)))
    (and (fx<= np ns) (string=? pfx (substring s 0 np)))))

(def (%str-index-from (s : :string) (needle : :string) (from : :fixnum))
  (let ((ns (string-length s)) (nn (string-length needle)))
    (if (or (fx<= nn 0) (fx> (fx+ from nn) ns))
      #f
      (let lp ((i from))
        (cond ((fx> (fx+ i nn) ns) #f)
              ((string=? (substring s i (fx+ i nn)) needle) i)
              (else (lp (fx+ i 1))))))))

(def (%parse-nonneg-int (s : :string) (default : :fixnum)) => :fixnum
  (let ((v (string->number s))) (if (and (fixnum? v) (fx>= v 0)) v default)))

(def (%split-char (s : :string) (ch : :char)) => :list
  (let ((n (string-length s)))
    (if (fx= n 0)
      '()
      (let lp ((i 0) (start 0) (acc '())) => :list
        (cond
          ((fx>= i n) (reverse (cons (substring s start n) acc)))
          ((char=? (string-ref s i) ch) (lp (fx+ i 1) (fx+ i 1) (cons (substring s start i) acc)))
          (else (lp (fx+ i 1) start acc)))))))

(def (%join-char (xs : :list) (ch : :char)) => :string
  (if (null? xs)
    ""
    (let ((sep (string ch)))
      (:- (let lp ((cur (cdr xs)) (acc (:- (car xs) :string)))
            (if (null? cur) acc (lp (cdr cur) (string-append acc sep (:- (car cur) :string)))))
          :string))))

(def (slot-dfa-strategy? strat-nm) => :boolean
  (and (string? strat-nm) (%str-prefix? "ecc-dfa:" strat-nm)))

(def (slot-dfa-encode-strategy (max-risk-mnats : :fixnum) (min-margin-bp : :fixnum)
                               (kind-str : :string) (payload-str : :string)) => :string
  (string-append "ecc-dfa:" (number->string (fxmax 0 (fxmin 105 max-risk-mnats))) ":"
                 (number->string (fxmax 0 (fxmin 10000 min-margin-bp))) ":"
                 kind-str ":" payload-str))

(def (slot-dfa-parse-strategy (strat-nm : :string))
  (let* ((rest (substring strat-nm 8 (string-length strat-nm)))
         (c1   (%str-index-from rest ":" 0))
         (c2   (and c1 (%str-index-from rest ":" (fx+ c1 1))))
         (c3   (and c2 (%str-index-from rest ":" (fx+ c2 1)))))
    (if (not (and c1 c2 c3))
      (values #f 105 500 "" "")
      (let ((knd (substring rest (fx+ c2 1) c3)))
        (values (fx> (string-length knd) 0)
                (%parse-nonneg-int (substring rest 0 c1) 105)
                (%parse-nonneg-int (substring rest (fx+ c1 1) c2) 500)
                knd
                (substring rest (fx+ c3 1) (string-length rest)))))))

(def (slot-collapse-strategy? strat-nm) => :boolean
  (and (string? strat-nm)
       (or (%str-prefix? "ecc-nodecode:" strat-nm)
           (%str-prefix? "ecc-nodecode-de:" strat-nm)
           (%str-prefix? "ecc-holedag:" strat-nm)
           (slot-dfa-strategy? strat-nm))))

(def (slot-collapse-encode-nodecode-strategy (max-risk-mnats : :fixnum)
                                             (min-margin-bp : :fixnum)
                                             (auto-esc? : :boolean)
                                             (options : :list)) => :string
  (string-append "ecc-nodecode:"
                 (number->string (fxmax 0 (fxmin 105 max-risk-mnats))) ":"
                 (number->string (fxmax 0 (fxmin 10000 min-margin-bp))) ":"
                 (if auto-esc? "1" "0") ":"
                 (%join-char options +unit-sep-char+)))

(def (slot-collapse-encode-nodecode-depth-strategy (max-risk-mnats : :fixnum)
                                                   (min-margin-bp : :fixnum)
                                                   (auto-esc? : :boolean)
                                                   (depth-layer : :fixnum)
                                                   (tail-lip-milli : :fixnum)
                                                   (options : :list)) => :string
  (let ((dl-s (if (fx< depth-layer 0) "auto" (number->string (fxmin 255 depth-layer))))
        (lm   (if (fx> tail-lip-milli 0) tail-lip-milli +dewc-default-tail-lip-milli+)))
    (string-append "ecc-nodecode-de:"
                   (number->string (fxmax 0 (fxmin 105 max-risk-mnats))) ":"
                   (number->string (fxmax 0 (fxmin 10000 min-margin-bp))) ":"
                   (if auto-esc? "1" "0") ":"
                   dl-s ":" (number->string lm) ":"
                   (%join-char options +unit-sep-char+))))

(def (slot-collapse-parse-hole-template (tmpl : :string))
  (let ((n (string-length tmpl)))
    (if (fx<= n 0)
      (values #f '() 0 0 0)
      (let lp ((pos 0) (segs '()) (ns 0) (nc 0) (no 0))
        (if (fx>= pos n)
          (let ((out (reverse segs)))
            (values (ecc-hole-dag-partition-valid? (length out) ns nc no 0) out ns nc no))
          (let ((o-idx (%str-index-from tmpl "{{" pos)))
            (if (not o-idx)
              (let ((tail (substring tmpl pos n)))
                (lp n (if (fx> (string-length tail) 0) (cons (list 'skeleton tail) segs) segs)
                    (if (fx> (string-length tail) 0) (fx+ ns 1) ns) nc no))
              (let ((c-idx (%str-index-from tmpl "}}" (fx+ o-idx 2))))
                (if (not c-idx)
                  (values #f '() 0 0 0)
                  (let* ((lit   (substring tmpl pos o-idx))
                         (segs1 (if (fx> (string-length lit) 0) (cons (list 'skeleton lit) segs) segs))
                         (ns1   (if (fx> (string-length lit) 0) (fx+ ns 1) ns))
                         (spec  (substring tmpl (fx+ o-idx 2) c-idx))
                         (nxt   (fx+ c-idx 2))
                         (delim (if (fx< nxt n) (string (string-ref tmpl nxt)) "")))
                    (cond
                      ((%str-prefix? "enum:" spec)
                       (let ((opts (%split-char (substring spec 5 (string-length spec)) #\|)))
                         (if (and (fx>= (length opts) 2) (fx<= (length opts) +ecc-max-closed-options+))
                           (lp nxt (cons (list 'closed opts) segs1) ns1 (fx+ nc 1) no)
                           (values #f '() 0 0 0))))
                      ((or (string=? spec "span") (%str-prefix? "span:" spec))
                       (let ((lim (if (fx> (string-length spec) 5)
                                    (fxmax 1 (fxmin 256 (%parse-nonneg-int (substring spec 5 (string-length spec)) 24)))
                                    24)))
                         (lp nxt (cons (list 'open lim delim) segs1) ns1 nc (fx+ no 1))))
                      (else (values #f '() 0 0 0)))))))))))))

(def (slot-collapse-encode-holedag-strategy (max-risk-mnats : :fixnum)
                                            (min-margin-bp : :fixnum)
                                            (segments : :list)) => :string
  (let ((parts
         (map (lambda (seg)
                (case (car seg)
                  ((skeleton) (string-append "S:" (cadr seg)))
                  ((closed)   (string-append "C:" (%join-char (cadr seg) +unit-sep-char+)))
                  ((open)     (string-append "O:" (number->string (cadr seg)) ":" (caddr seg)))
                  (else       "S:")))
              segments)))
    (string-append "ecc-holedag:"
                   (number->string (fxmax 0 (fxmin 105 max-risk-mnats))) ":"
                   (number->string (fxmax 0 (fxmin 10000 min-margin-bp))) ":"
                   (%join-char parts +record-sep-char+))))
