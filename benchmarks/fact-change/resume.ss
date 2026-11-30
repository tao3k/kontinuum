;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;; Emit the actor's event, then read a versioned repair decision on stdin.
(import :std/control :std/sync/fiber :std/actor (only-in :std/encoding/json json->string))
(def await-price (make-effect 'wait-for-price))
(def protocol "/kontinuum/bench/fact-change")
(with-actor-nursery
 (lambda (actors)
   (def owner
     (nursery-spawn-actor/name actors 'quote-owner
       (lambda ()
         (let loop ((issued '()) (generation 0) (price 180))
           (<- protocol: protocol
               (['issue id] (--> price) (loop (cons id issued) generation price))
               (['change next] (--> (list 'price-changed (1+ generation) 'q price next))
                               (loop issued (1+ generation) next))
               ('finish (--> (list (reverse issued) generation))))))))
   (def resumed '())
   (def eligible '())
   (def saved (make-hash-table-eqv))
   (run-fibers
    (lambda ()
      (for-each
       (lambda (id)
         (let ((old-price (fiber-actor-call owner (list 'issue id) protocol)))
           (with-handler
            (((await-price k branch) (hash-put! saved branch k))
             (return: (v) v))
            (let ((new-price (perform await-price id)))
              (set! resumed (cons (list id old-price new-price) resumed))))))
       '(1 2 3))
      (let (event (fiber-actor-call owner '(change 240) protocol))
        (write event) (newline) (force-output)
        (let (decision (read))
          (unless (and (pair? decision) (eq? (car decision) 'repair)
                       (= (cadr event) (cadr decision))) (error "stale repair" decision))
          (set! eligible (cadddr decision))
          (for-each (lambda (entry) (resume (hash-ref saved (car entry)) (cadr entry)))
                    (caddr decision))))))
   (def receipts (->> owner 'finish protocol))
   (unless (and (equal? resumed '((2 180 190))) (equal? receipts '((1 2 3) 1)))
     (error "incorrect resumes or repeated actor effects" resumed receipts))
   (write (list 'resumed resumed 'actor-receipts receipts))
   (newline)
   (displayln (json->string (hash ("resumed" (list->vector (map car resumed)))
                                  ("eligible" (list->vector (map list->vector eligible))))))))
