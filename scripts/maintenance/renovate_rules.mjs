// Exercise the pinned Renovate rule evaluator locally. This adapter does not
// import lookupUpdates or request release metadata.
import { readFileSync, writeFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';

const [dist, snapshot, output] = process.argv.slice(2);
const from = (file) => import(pathToFileURL(dist + '/' + file).href);
const { getConfig } = await from('config/defaults.js');
const { getManagerConfig, mergeChildConfig } = await from('config/index.js');
const { getDefaultConfig } = await from('modules/datasource/index.js');
const { getDefaultVersioning } = await from('modules/datasource/common.js');
const { get: getVersioning } = await from('modules/versioning/index.js');
const { applyPackageRules } = await from('util/package-rules/index.js');
const { filterVersions } = await from('workers/repository/process/lookup/filter.js');

const native = JSON.parse(readFileSync(snapshot, 'utf8')).native_extraction;
const config = mergeChildConfig(getConfig(), native.resolved_repository_config);
const fields = ['groupName', 'groupSlug', 'minimumGroupSize', 'registryUrls',
  'allowedVersions', 'enabled', 'dependencyDashboardApproval', 'ignoreDeps', 'ignorePaths'];
const ceilingProbes = {
  '<=2.4.20': ['2.4.19', '2.4.20', '2.5.0-RC', '2.5.0', '999.0.0'],
  '<=1.4.5': ['1.4.4', '1.4.5', '1.5.0', '999.0.0'],
};

function probeCeiling(evaluated, observed) {
  const versions = ceilingProbes[evaluated.allowedVersions];
  if (!versions) return null;

  const api = getVersioning(evaluated.versioning);
  const releases = versions.map((version) => ({ version }));
  const pass = (baseline) => filterVersions(evaluated, baseline, '', releases, api).map(({ version }) => version);
  return { inputs: versions, historicalControl: versions[0], controlAccepted: pass(versions[0]),
    observedAccepted: pass(observed) };
}

const rows = [];
for (const [manager, files] of Object.entries(native.managers)) {
  for (const file of files) {
    const packageFile = { packageFile: file.file };
    if (file.registryUrls) packageFile.registryUrls = file.registryUrls;
    const fileConfig = mergeChildConfig(getManagerConfig(config, manager), packageFile);
    for (const dep of file.dependencies) {
      let input = mergeChildConfig(fileConfig, { ...dep, packageName: dep.packageName ?? dep.depName });
      input = mergeChildConfig(input, await getDefaultConfig(input.datasource));
      input.versioning ??= getDefaultVersioning(input.datasource);
      // A token skip would normally prevent lookup. Keep that status and
      // probe static policy independently, without a token or a real update.
      const evaluated = await applyPackageRules(input, 'pre-lookup');
      const major = await applyPackageRules({ ...evaluated, updateType: 'major' }, 'update-type');
      rows.push({ manager, file: file.file, name: dep.depName ?? dep.packageName,
        version: dep.currentValue ?? dep.lockedVersion ?? null, datasource: dep.datasource,
        extractionSkipReason: dep.skipReason ?? null,
        rules: Object.fromEntries(fields.filter((key) => evaluated[key] != null).map((key) => [key, evaluated[key]])),
        controlledCeilingProbe: probeCeiling(evaluated, dep.currentValue ?? dep.lockedVersion),
        syntheticMajorRequiresDashboardApproval: major.dependencyDashboardApproval === true });
    }
  }
}
writeFileSync(output, JSON.stringify(rows));
