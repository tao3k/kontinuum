// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package GraphIrSnapshots {
    private import ScalarValues::*;

    item def PathAppendRecord {
        doc /* The effective path registry is a source of executable control.
           Its immutable descriptor binds this append to its parent and body.
           Root identities include the registry incarnation. The append makes
           both the alternative and its descriptor visible in one publication. */
        attribute parentRoot : Integer; attribute childRoot : Integer;
        attribute occurrenceId : Integer; attribute family : Integer; attribute pathBody : Integer;
    }
    calc def ActivatePathAppend {
        doc /* Successful conditional publication on the effective registry.
           Unpublished children cannot execute. A losing writer must rebase. */
        in live : Integer; in item record : PathAppendRecord; return : Integer;
        if live>=0 and record.parentRoot==live and record.childRoot>=0 and record.childRoot!=live and
            record.occurrenceId>=0 and record.family>=0 and record.pathBody>=0 ? record.childRoot else live
    }
    calc def SamePathAppend {
        in item sealed : PathAppendRecord; in item offered : PathAppendRecord; return : Boolean;
        sealed.parentRoot==offered.parentRoot and sealed.childRoot==offered.childRoot and
            sealed.occurrenceId==offered.occurrenceId and sealed.family==offered.family and
            sealed.pathBody==offered.pathBody
    }

    item def GraphSnapshot {
        attribute scopeId : Integer;
        attribute revision : Integer;
        attribute ruleProgramId : Integer;
    }
    calc def SameSnapshot {
        in a : GraphSnapshot;
        in b : GraphSnapshot;
        return : Boolean;
        a.scopeId == b.scopeId and a.ruleProgramId == b.ruleProgramId and a.revision == b.revision
    }

    item def GraphChange {
        item previousHead : GraphSnapshot;
        item newHead : GraphSnapshot;
        item changedKeys[0..*];
        item changedRelations[0..*];
    }
    action def PublishPooSnapshot {
        doc /* Successful publication by Compiler.graph-ir. POO installs the prepared immutable snapshot and its index at the expected head in one operation. Emit the change after publication. */
        in item authoritativeBase : GraphSnapshot;
        in item prepared : GraphChange;
        out item published : GraphChange;
        bind prepared = published;
        assert constraint {
            SameSnapshot(authoritativeBase, published.previousHead) and
                published.previousHead.scopeId == published.newHead.scopeId and
                published.previousHead.revision < published.newHead.revision
        }
    }

    item sourceVersion : GraphSnapshot[0..*];

    calc def MayReuseC4Order {
        doc /* POO resolves an exact normalized declaration identity for each name in the
           old successful precedence list, in its original order. Each identity covers
           the name, ordered parent groups and suffix flag under the bound policy.
           A missing lookup has a negative identity. ASCENT must cover this entire
           footprint and independently establish uniqueness of reachable names. */
        in item oldHead : GraphSnapshot; in item freshHead : GraphSnapshot;
        in oldIds : Integer[1..*] ordered nonunique;
        in resolvedIds : Integer[0..*] ordered nonunique;
        in reachableUnique : Boolean; return : Boolean;
        attribute n : Integer = oldIds->SequenceFunctions::size();
        if not reachableUnique or oldHead.scopeId != freshHead.scopeId or
            oldHead.ruleProgramId != freshHead.ruleProgramId or resolvedIds->SequenceFunctions::size() != n
        ? false else (1..n)->ControlFunctions::forAll { in i : Integer;
            oldIds#(i) >= 0 and oldIds#(i) == resolvedIds#(i) }
    }

    calc def CoversAttentionEdit {
        doc /* Immutable handles include publisher incarnation and branch identity. The complete
           edit journal and its destination tiles belong to the same publication. */
        in donor : Integer; in live : Integer; in journalBase : Integer; in journalTip : Integer;
        in sealed : Boolean; return : Boolean;
        donor >= 0 and live >= 0 and donor == journalBase and live == journalTip and sealed
    }
}
