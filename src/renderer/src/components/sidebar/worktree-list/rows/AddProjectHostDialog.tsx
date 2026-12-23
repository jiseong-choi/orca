import { useMemo, useState } from 'react'
import { Monitor } from 'lucide-react'
import { Button } from '@/components/ui/button'
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogHeader,
  DialogTitle
} from '@/components/ui/dialog'
import { SetProjectLocationDialog } from '@/components/new-workspace/project-location/SetProjectLocationDialog'
import { useTranslate } from '@/i18n/use-translate'
import { useAppStore } from '@/store'
import { appStoreActions } from '@/store/actions'
import { useRuntimeStatusByEnvironmentId } from '@/store/slices/runtime-status/views/use-runtime-status-view'
import { getProjectHostSetupProjectionFromState } from '@/store/projects/project-host-setup-selector'
import { useProjectHostSetupProjection } from '@/store/projects/use-project-host-setup-projection'
import { buildComposerHosts } from '@/lib/workspace/creation/new-workspace-composer-hosts'
import {
  buildProjectHostSetupOptions,
  type NeedsSetupProjectHostOption
} from '@/lib/workspace/creation/project-host-setup-options'
import { resolveProjectCloneUrlPrefill } from '@/lib/workspace/creation/project-clone-url-prefill'
import { groupProjectCheckouts } from '../../../../../../shared/project/grouping/project-grouping-settings'
import { getProjectHostSetupForRepo } from '../../../../../../shared/project/host-setup/project-host-setup-lookup'
import { getRepoKind } from '../../../../../../shared/repository/repo-kind'
import type { Repo } from '../../../../../../shared/repository/repo-types'
import { useAppStoreKey } from '@/store/use-app-store-keys'

export function AddProjectHostDialog({ repo, onClose }: { repo: Repo; onClose: () => void }) {
  const t = useTranslate()
  const [selected, setSelected] = useState<NeedsSetupProjectHostOption | null>(null)
  const { projects, setups } = useProjectHostSetupProjection()
  const repos = useAppStoreKey('repos')
  const projectId = getProjectHostSetupForRepo(setups, repo).projectId
  const project = projects.find((row) => row.id === projectId)
  const settings = useAppStoreKey('settings')
  const sshTargetLabels = useAppStoreKey('sshTargetLabels')
  const sshConnectionStates = useAppStoreKey('sshConnectionStates')
  const runtimeEnvironments = useAppStoreKey('runtimeEnvironments')
  const statuses = useRuntimeStatusByEnvironmentId()
  const available = useMemo(
    () =>
      buildComposerHosts(
        { repos, settings, sshTargetLabels, sshConnectionStates, runtimeEnvironments },
        statuses
      ),
    [repos, settings, sshTargetLabels, sshConnectionStates, runtimeEnvironments, statuses]
  )
  const options = buildProjectHostSetupOptions({
    projectId,
    projectHostSetups: setups,
    eligibleRepos: repos,
    hosts: available
  }).filter(
    (row): row is NeedsSetupProjectHostOption =>
      row.kind === 'needs-setup' && !row.hostId.startsWith('ssh:')
  )
  const projectName = project?.displayName ?? repo.displayName

  function showTogether() {
    const state = useAppStore.getState()
    const next = groupProjectCheckouts(
      projectId,
      getProjectHostSetupProjectionFromState(state).setups,
      state.settings?.projectGroupingOverrides
    )
    void appStoreActions.updateSettings({ projectGroupingOverrides: next })
    void appStoreActions.fetchAllWorktrees()
    onClose()
  }

  if (selected) {
    return (
      <SetProjectLocationDialog
        option={selected}
        projectName={projectName}
        projectKind={getRepoKind(repo)}
        defaultCloneUrl={resolveProjectCloneUrlPrefill(projects, repos, projectId)}
        onClose={onClose}
        onReady={showTogether}
      />
    )
  }

  return (
    <Dialog
      open
      onOpenChange={(open) => {
        if (!open) {
          onClose()
        }
      }}
    >
      <DialogContent className="sm:max-w-md">
        <DialogHeader>
          <DialogTitle>{t('custom.projectHosts.add', 'Add host to project')}</DialogTitle>
          <DialogDescription>
            {t('custom.projectHosts.choose', 'Choose a host for {{project}}.', {
              project: projectName
            })}
          </DialogDescription>
        </DialogHeader>
        {new Set(
          setups
            .filter((setup) => setup.projectId === projectId && setup.setupState === 'ready')
            .map((setup) => setup.hostId)
        ).size > 1 ? (
          <Button variant="secondary" onClick={showTogether}>
            {t('custom.projectHosts.group', 'Show this project together')}
          </Button>
        ) : null}
        <div className="scrollbar-sleek grid max-h-72 gap-1 overflow-y-auto">
          {options.map((option) => (
            <Button
              key={option.id}
              variant="outline"
              className="h-auto justify-start whitespace-normal"
              disabled={!option.canSetLocation}
              onClick={() => setSelected(option)}
            >
              <Monitor className="size-4" />
              <span className="min-w-0 text-left">
                <span className="block">{option.label}</span>
                {!option.canSetLocation && (
                  <span className="block text-xs text-muted-foreground">{option.detail}</span>
                )}
              </span>
            </Button>
          ))}
          {options.length === 0 && (
            <p className="text-sm text-muted-foreground">
              {t('custom.projectHosts.none', 'Connect another Orca host to add a checkout here.')}
            </p>
          )}
        </div>
      </DialogContent>
    </Dialog>
  )
}
