// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package MetalEditRows {
    private import ScalarValues::*;
    private import SequenceFunctions::size;
    private import EditKvPages::*;

    calc def TableEntriesToPublish {
        in oldIds : Integer[0..*] ordered;
        in nextIds : Integer[1..*] ordered;
        in exactBinding : Boolean;
        in safeAppend : Boolean;
        return : Integer;
        if exactBinding and oldIds == nextIds ? 0
        else if safeAppend and nextIds->size() > oldIds->size() and
            SameLeadingPages(oldIds, nextIds, oldIds->size()) ? nextIds->size() - oldIds->size()
        else nextIds->size()
    }
    item def PublishedEditRow {
        doc /* Device-visible request row addressed by every token row for this branch. The resident-row ABI and queue namespace belong to the binding. */
        item tableRoot : ResidentEditTable;
        item deviceNamespace;
        item tableFormat;
    }
    action def PublishResidentEditRow {
        doc /* Native owner operates on a directly addressable request row. Rebuilding on mismatch uses idle or fresh backing. Publication cannot modify a row still visible to an older command. */
        in item previous : PublishedEditRow[0..1];
        in item requested : PublishedEditRow;
        in previousBackingQuiescent : Boolean;
        in previousIsImmediateParent : Boolean;
        attribute samePhysicalRow : Boolean = previous->size() == 1 and previous.tableRoot.tableStorage == requested.tableRoot.tableStorage
            and previous.tableRoot.rowId == requested.tableRoot.rowId;
        attribute sameBacking : Boolean = samePhysicalRow and
            previous.deviceNamespace == requested.deviceNamespace and previous.tableFormat == requested.tableFormat and
            previous.tableRoot.arena == requested.tableRoot.arena and previous.tableRoot.owner == requested.tableRoot.owner and
            previous.tableRoot.executionProfile == requested.tableRoot.executionProfile;
        attribute exactBinding : Boolean = sameBacking and previous.tableRoot == requested.tableRoot;
        out entriesWritten : Integer = if previous->size() == 0 ? requested.tableRoot.pageIds->size()
            else TableEntriesToPublish(previous.tableRoot.pageIds, requested.tableRoot.pageIds, exactBinding,
                sameBacking and previousBackingQuiescent and previousIsImmediateParent);
        assert constraint { not samePhysicalRow or entriesWritten == 0 or previousBackingQuiescent }
    }
}
