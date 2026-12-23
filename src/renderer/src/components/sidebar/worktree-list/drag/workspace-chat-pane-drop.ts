import { useAppStore } from '@/store'
import { selectActiveTabForWorktree } from '@/store/slices/tabs/active-tab-selection'
import { getActiveSidebarWorkspaceId } from '../../../../../../shared/workspace/identity/workspace-scope'
import { getExecutionHostIdFromWorktreeHostIdentity } from '../../../../../../shared/worktree/host-qualified-identity'
import {
  findTabGroupPanelUnderPointer,
  getTabGroupBodyRect
} from '@/components/tab-group/drag/tab-group-panel-split-target'
import { resolveDropZone } from '@/components/tab-group/drag/tab-drop-zone'
import {
  linkedChatOwner,
  openLinkedChat,
  targetFor
} from '@/components/native-chat/linked-tabs/open-linked-chat'
import { isWorkspaceKanbanSidebarDropPointInBoard } from '../../workspace-board/drag/workspace-kanban-sidebar-drop'
import type { WorktreePointerDrag } from './row-state'
import type { Tab } from '../../../../../../shared/workspace-layout/tab-groups/tab-types'

/** Use the selected native chat, or the most recently focused native chat on this copy. */
export function draggedWorkspaceChat(
  drag: Pick<WorktreePointerDrag, 'worktreeId' | 'worktreeKey'>
) {
  const state = useAppStore.getState()
  const owner = getExecutionHostIdFromWorktreeHostIdentity(drag.worktreeKey) ?? 'local'
  const eligible = (tab: Tab | null) =>
    tab?.worktreeId === drag.worktreeId && linkedChatOwner(tab) === owner
  const front = selectActiveTabForWorktree(state, drag.worktreeId)
  if (front && eligible(front)) {
    return { tab: front, owner }
  }

  const tab = state.unifiedTabsByWorktree[drag.worktreeId]
    ?.filter(eligible)
    .toSorted((a, b) => (b.lastFocusedAt ?? b.createdAt) - (a.lastFocusedAt ?? a.createdAt))[0]
  return tab ? { tab, owner } : null
}

export function commitWorkspaceChatPaneDrop(
  event: PointerEvent,
  drag: WorktreePointerDrag
): boolean {
  if (
    drag.pickedCopies.length !== 1 ||
    isWorkspaceKanbanSidebarDropPointInBoard(event.clientX, event.clientY)
  ) {
    return false
  }
  const state = useAppStore.getState()
  const active = getActiveSidebarWorkspaceId(state.activeWorkspaceKey, state.activeWorktreeId)
  if (!active || state.activeView !== 'terminal') {
    return false
  }
  const point = { x: event.clientX, y: event.clientY }
  const panel = findTabGroupPanelUnderPointer(active, point)
  if (!panel) {
    return false
  }
  const rect = getTabGroupBodyRect(panel.groupId, active)
  const destination = targetFor(active, panel.groupId)
  if (
    !rect ||
    !destination ||
    point.x < rect.left ||
    point.x > rect.right ||
    point.y < rect.top ||
    point.y > rect.bottom
  ) {
    return false
  }
  const source = draggedWorkspaceChat(drag)
  if (!source) {
    return false
  }
  const zone = resolveDropZone(rect, point)
  openLinkedChat(
    { ...destination, ...(zone !== 'center' ? { splitDirection: zone } : {}) },
    source.tab,
    source.owner
  )
  return true
}
