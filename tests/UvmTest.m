classdef UvmTest < matlab.unittest.TestCase
%UVMTEST  End-to-end tests against local git repositories.
%   Every test gets a fresh UVM_HOME and project folder, so the user's real
%   cache and config are never touched.
%
%   Fixture repositories:
%     lib_a  tags v1.0.0, v1.1.0 (annotated), v2.0.0; lib_a_version() returns the version
%     lib_b  v0.1.0 needs lib_a ^1.0, v0.2.0 needs lib_a ^1.1
%     lib_c  no tags, branch main, code in src/
%     clash  defines lib_a_version() too
%     registry  index.json listing lib_a, lib_b and clash

    properties
        Fixtures
        Repos
        Project
    end

    methods (TestClassSetup)
        function addToolbox(tc)
            here = fileparts(mfilename('fullpath'));
            tc.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(here, '..', 'toolbox')));
        end

        function createRepos(tc)
            tc.Fixtures = tempname;
            mkdir(tc.Fixtures);
            tc.addTeardown(@() rmdir(tc.Fixtures, 's'));

            a = tc.newRepo('lib_a');
            writeFile(fullfile(a, 'LICENSE'), sprintf(['MIT License\n\nPermission is hereby granted, ' ...
                'free of charge, to any person obtaining a copy of this software...\n']));
            for v = {'1.0.0', '1.1.0', '2.0.0'}
                writeFile(fullfile(a, 'lib_a_version.m'), ...
                    sprintf('function v = lib_a_version()\nv = ''%s'';\nend\n', v{1}));
                commitAll(a);
                if strcmp(v{1}, '1.1.0')
                    gitIn(a, 'tag', '-a', ['v' v{1}], '-m', 'annotated');
                else
                    gitIn(a, 'tag', ['v' v{1}]);
                end
            end

            b = tc.newRepo('lib_b');
            writeFile(fullfile(b, 'lib_b_hello.m'), sprintf('function s = lib_b_hello()\ns = [''b uses '' lib_a_version()];\nend\n'));
            for step = {{'0.1.0', '^1.0'}, {'0.2.0', '^1.1'}}
                writeFile(fullfile(b, 'uvm.json'), sprintf( ...
                    '{"name": "lib_b", "version": "%s", "dependencies": {"lib_a": "%s"}}', step{1}{:}));
                commitAll(b);
                gitIn(b, 'tag', ['v' step{1}{1}]);
            end

            c = tc.newRepo('lib_c');
            mkdir(fullfile(c, 'src'));
            writeFile(fullfile(c, 'uvm.json'), '{"name": "lib_c", "paths": ["src"]}');
            writeFile(fullfile(c, 'src', 'lib_c_hello.m'), sprintf('function s = lib_c_hello()\ns = ''c'';\nend\n'));
            commitAll(c);

            clash = tc.newRepo('clash');
            writeFile(fullfile(clash, 'lib_a_version.m'), sprintf('function v = lib_a_version()\nv = ''clash'';\nend\n'));
            commitAll(clash);
            gitIn(clash, 'tag', 'v1.0.0');

            % Like many third-party libraries: no uvm.json, no tags, code in subfolders.
            nested = tc.newRepo('nested');
            mkdir(fullfile(nested, 'code', 'deep'));
            mkdir(fullfile(nested, 'code', '.hidden'));
            writeFile(fullfile(nested, 'code', 'nested_top.m'), sprintf('function s = nested_top()\ns = ''top'';\nend\n'));
            writeFile(fullfile(nested, 'code', 'deep', 'nested_deep.m'), sprintf('function s = nested_deep()\ns = ''deep'';\nend\n'));
            writeFile(fullfile(nested, 'code', '.hidden', 'nested_hidden.m'), sprintf('function s = nested_hidden()\ns = ''hidden'';\nend\n'));
            writeFile(fullfile(nested, 'COPYING'), sprintf('GNU GENERAL PUBLIC LICENSE\nVersion 3, 29 June 2007\n'));
            commitAll(nested);

            reg = tc.newRepo('registry');
            index = struct('packages', struct( ...
                'lib_a', struct('url', a), 'lib_b', struct('url', b), 'clash', struct('url', clash), ...
                'nested', struct('url', nested, 'branch', 'main', 'paths', {{'code/**'}}, ...
                    'description', 'Deeply organized example code'), ...
                'with_deps', struct('url', nested, 'branch', 'main', 'paths', {{'code'}}, ...
                    'dependencies', struct('lib_a', '^1.0')), ...
                'plain', nested));
            writeFile(fullfile(reg, 'index.json'), jsonencode(index));
            commitAll(reg);

            % Tagged, no uvm.json, code in src/: uvm has to guess where the code is.
            srcrepo = tc.newRepo('srcrepo');
            mkdir(fullfile(srcrepo, 'src'));
            writeFile(fullfile(srcrepo, 'README.md'), 'Code is in src.');
            writeFile(fullfile(srcrepo, 'src', 'src_fn.m'), sprintf('function s = src_fn()\ns = ''src'';\nend\n'));
            commitAll(srcrepo);
            gitIn(srcrepo, 'tag', 'v1.0.0');

            tc.Repos = struct('a', a, 'b', b, 'c', c, 'clash', clash, 'nested', nested, ...
                'srcrepo', srcrepo, 'registry', reg);
        end
    end

    methods (TestMethodSetup)
        function freshProject(tc)
            work = tempname;
            mkdir(work);
            tc.addTeardown(@() rmdir(work, 's'));
            tc.applyFixture(matlab.unittest.fixtures.EnvironmentVariableFixture( ...
                'UVM_HOME', fullfile(work, 'home')));
            tc.Project = fullfile(work, 'project');
            mkdir(tc.Project);
            tc.applyFixture(matlab.unittest.fixtures.CurrentFolderFixture(tc.Project));
            tc.addTeardown(@() uvm.internal.deactivate(false));
            uvm('registry', 'add', 'test', tc.Repos.registry, '--quiet');
            uvm('init', '--quiet');
        end
    end

    methods (Test)
        function initWritesManifest(tc)
            m = jsondecode(fileread('uvm.json'));
            tc.verifyEqual(m.name, 'project');
            tc.verifyEqual(m.matlab, ['>=R' version('-release')]);
            tc.verifyError(@() uvm('init'), 'uvm:projectExists');
        end

        function addFromRegistryPinsLatest(tc)
            uvm add lib_a --quiet
            m = jsondecode(fileread('uvm.json'));
            tc.verifyEqual(m.dependencies.lib_a, '^2.0.0');
            tc.verifyEqual(lib_a_version(), '2.0.0');
            packages = uvm('list');
            tc.verifyEqual(packages.version, '2.0.0');
            tc.verifyEqual(packages.ref, 'v2.0.0');
        end

        function addWithConstraint(tc)
            uvm add lib_a@~1.0 --quiet
            tc.verifyEqual(lib_a_version(), '1.0.0');
            m = jsondecode(fileread('uvm.json'));
            tc.verifyEqual(m.dependencies.lib_a, '~1.0');
        end

        function annotatedTagResolvesToCommit(tc)
            uvm add lib_a@=1.1.0 --quiet
            tc.verifyEqual(lib_a_version(), '1.1.0');
        end

        function transitiveDependencies(tc)
            uvm add lib_b --quiet
            packages = uvm('list');
            tc.verifyEqual({packages.name}, {'lib_a', 'lib_b'});
            % lib_b 0.2.0 needs lib_a ^1.1, so 2.0.0 is out and 1.1.0 is the newest fit.
            tc.verifyEqual(packages(1).version, '1.1.0');
            tc.verifyEqual(lib_b_hello(), 'b uses 1.1.0');
        end

        function conflictingRequirementsFail(tc)
            uvm add lib_b --quiet
            tc.verifyError(@() uvm('add', 'lib_a@^2', '--quiet'), 'uvm:noVersion');
            % A failed add leaves the project as it was.
            m = jsondecode(fileread('uvm.json'));
            tc.verifyFalse(isfield(m.dependencies, 'lib_a'));
            tc.verifyEqual(lib_b_hello(), 'b uses 1.1.0');
        end

        function lockKeepsVersionsUntilUpgrade(tc)
            repo = fullfile(tc.Fixtures, 'moving');
            copyfile(tc.Repos.a, repo);
            tc.addTeardown(@() rmdir(repo, 's'));
            uvm('add', repo, '--version', '^1.0', '--name', 'moving', '--quiet');
            tc.verifyEqual(lib_a_version(), '1.1.0');

            writeFile(fullfile(repo, 'lib_a_version.m'), sprintf('function v = lib_a_version()\nv = ''1.2.0'';\nend\n'));
            commitAll(repo);
            gitIn(repo, 'tag', 'v1.2.0');

            uvm lock --quiet
            tc.verifyEqual(lib_a_version(), '1.1.0');
            uvm sync --upgrade --quiet
            tc.verifyEqual(lib_a_version(), '1.2.0');
        end

        function gitDependencyWithoutTagsFollowsBranch(tc)
            uvm('add', tc.Repos.c, '--quiet');
            m = jsondecode(fileread('uvm.json'));
            tc.verifyEqual(m.dependencies.lib_c, struct('git', tc.Repos.c, 'branch', 'main'));
            tc.verifyEqual(lib_c_hello(), 'c');
            packages = uvm('list');
            tc.verifyEqual(packages.kind, 'branch');
        end

        function removeAndDeactivate(tc)
            uvm add lib_a --quiet
            tc.verifyEqual(exist('lib_a_version', 'file'), 2);
            uvm deactivate --quiet
            tc.verifyEqual(exist('lib_a_version', 'file'), 0);
            uvm activate --quiet
            tc.verifyEqual(exist('lib_a_version', 'file'), 2);
            uvm remove lib_a --quiet
            tc.verifyEqual(exist('lib_a_version', 'file'), 0);
            tc.verifyEmpty(uvm('list'));
        end

        function activateWorksFromSubfolder(tc)
            uvm add lib_a --quiet
            uvm deactivate --quiet
            mkdir('analysis');
            cd('analysis');
            uvm activate --quiet
            tc.verifyEqual(lib_a_version(), '2.0.0');
        end

        function syncInstallsFromLockOnly(tc)
            uvm add lib_b --quiet
            lockBefore = fileread('uvm.lock');
            uvm deactivate --quiet
            uvm cache clean --quiet
            uvm sync --quiet
            tc.verifyEqual(fileread('uvm.lock'), lockBefore);
            tc.verifyEqual(lib_b_hello(), 'b uses 1.1.0');
        end

        function runScript(tc)
            uvm add lib_a --quiet
            writeFile('job.m', 'uvmTestResult = lib_a_version();');
            uvm run job.m --quiet
            tc.verifyEqual(evalin('base', 'uvmTestResult'), '2.0.0');
            evalin('base', 'clear uvmTestResult');
        end

        function shadowingIsReported(tc)
            uvm add lib_a --quiet
            tc.verifyWarning(@() uvm('add', 'clash', '--quiet'), 'uvm:shadowing');
        end

        function missingToolboxIsReported(tc)
            m = jsondecode(fileread('uvm.json'));
            m.toolboxes = {'Imaginary Toolbox'};
            uvm.internal.writeManifest('uvm.json', m);
            tc.verifyWarning(@() uvm('sync', '--quiet'), 'uvm:missingToolbox');
        end

        function frozenRequiresMatchingLock(tc)
            tc.verifyError(@() uvm('sync', '--frozen', '--quiet'), 'uvm:noLock');
            uvm add lib_a --quiet
            uvm sync --frozen --quiet
            lockBefore = fileread('uvm.lock');

            m = jsondecode(fileread('uvm.json'));
            m.dependencies.lib_a = '^1.0';
            uvm.internal.writeManifest('uvm.json', m);
            tc.verifyError(@() uvm('sync', '--frozen', '--quiet'), 'uvm:lockOutdated');
            tc.verifyError(@() uvm('test', '--frozen', '--quiet'), 'uvm:lockOutdated');
            tc.verifyEqual(fileread('uvm.lock'), lockBefore);
        end

        function testCommand(tc)
            uvm add lib_a --quiet
            mkdir('tests');
            writeFile(fullfile('tests', 'SampleTest.m'), sprintf([ ...
                'function tests = SampleTest\ntests = functiontests(localfunctions);\nend\n' ...
                'function testUsesDependency(tc)\nverifyEqual(tc, lib_a_version(), ''2.0.0'');\nend\n']));
            results = uvm('test', '--frozen', '--junit', 'results.xml', '--quiet');
            tc.verifyEqual(numel(results), 1);
            tc.verifyTrue(results.Passed);
            tc.verifyTrue(contains(fileread('results.xml'), 'testUsesDependency'));

            writeFile(fullfile('tests', 'BrokenTest.m'), sprintf([ ...
                'function tests = BrokenTest\ntests = functiontests(localfunctions);\nend\n' ...
                'function testFails(tc)\nverifyFail(tc, ''on purpose'');\nend\n']));
            tc.verifyError(@() evalc('uvm test --quiet'), 'uvm:testsFailed');
        end

        function matlabProjectHooks(tc)
            uvm add lib_a --quiet
            uvm project --quiet
            proj = currentProject;
            tc.addTeardown(@() closeIfOpen(proj));
            tc.verifyTrue(any(endsWith(string(proj.StartupFiles), 'uvm_project_startup.m')));
            tc.verifyTrue(any(endsWith(string(proj.ShutdownFiles), 'uvm_project_shutdown.m')));
            tc.verifyEqual(lib_a_version(), '2.0.0');

            close(proj);
            tc.verifyEqual(exist('lib_a_version', 'file'), 0);
            proj = openProject(tc.Project);
            tc.verifyEqual(lib_a_version(), '2.0.0');

            uvm project --remove --quiet
            tc.verifyFalse(isfolder(fullfile(tc.Project, 'resources', 'uvm')));
            tc.verifyEmpty(proj.StartupFiles);
        end

        function concurrentInstallKeepsFirstCopy(tc)
            dest = fullfile(tc.Project, 'cache', 'pkg');
            first = uvm.internal.stagingFolder(dest);
            second = uvm.internal.stagingFolder(dest);
            tc.verifyNotEqual(first, second);
            mkdir(first);
            writeFile(fullfile(first, 'a.txt'), 'first');
            mkdir(second);
            writeFile(fullfile(second, 'a.txt'), 'second');
            uvm.internal.commitFolder(first, dest);
            uvm.internal.commitFolder(second, dest);
            tc.verifyEqual(fileread(fullfile(dest, 'a.txt')), 'first');
            tc.verifyFalse(isfolder(second));
        end

        function registryBranchAndRecursivePaths(tc)
            uvm add nested --quiet
            tc.verifyEqual(nested_top(), 'top');
            tc.verifyEqual(nested_deep(), 'deep');
            tc.verifyEqual(exist('nested_hidden', 'file'), 0);
            packages = uvm('list');
            tc.verifyEqual(packages.kind, 'branch');
            tc.verifyEqual(packages.ref, 'main');
            tc.verifyEqual(packages.paths, {'code/**'});
            m = jsondecode(fileread('uvm.json'));
            tc.verifyEqual(m.dependencies.nested, '*');
        end

        function registryEntryWithoutBranchNeedsTags(tc)
            % "plain" points at the same untagged repository but gives no branch.
            tc.verifyError(@() uvm('add', 'plain', '--quiet'), 'uvm:noVersion');
        end

        function versionConstraintOnBranchPackageWarns(tc)
            tc.verifyWarning(@() uvm('add', 'nested@^1.0', '--quiet'), 'uvm:uncheckedConstraint');
            tc.verifyEqual(nested_top(), 'top');
        end

        function registryEntryDependencies(tc)
            % The repository has no uvm.json; its registry entry supplies the dependencies.
            uvm add with_deps --quiet
            packages = uvm('list');
            tc.verifyEqual({packages.name}, {'lib_a', 'with_deps'});
            tc.verifyEqual(packages(1).version, '1.1.0');
            tc.verifyEqual(packages(2).dependencies, {'lib_a'});
            tc.verifyEqual(nested_top(), 'top');
            tc.verifyEqual(lib_a_version(), '1.1.0');
        end

        function gitDependencyWithDependencies(tc)
            m = jsondecode(fileread('uvm.json'));
            m.dependencies.nested = struct('git', tc.Repos.nested, 'branch', 'main', ...
                'dependencies', struct('lib_a', '~1.0'));
            uvm.internal.writeManifest('uvm.json', m);
            uvm sync --quiet
            tc.verifyEqual(lib_a_version(), '1.0.0');
        end

        function gitDependencyWithPaths(tc)
            m = jsondecode(fileread('uvm.json'));
            m.dependencies.nested = struct('git', tc.Repos.nested, 'branch', 'main', 'paths', {{'code'}});
            uvm.internal.writeManifest('uvm.json', m);
            uvm sync --quiet
            tc.verifyEqual(nested_top(), 'top');
            tc.verifyEqual(exist('nested_deep', 'file'), 0);
        end

        function searchRegistries(tc)
            results = uvm('search', 'nested', '--registry');
            tc.verifyEqual(results(1).name, 'nested');
            tc.verifyEqual(results(1).add, 'uvm add nested');
            tc.verifyEqual(results(1).note, 'registry "test"');

            % Descriptions are searched too, and every word has to match.
            byDescription = uvm('search', 'organized', 'example', '--registry');
            tc.verifyEqual({byDescription.name}, {'nested'});
            tc.verifyEmpty(uvm('search', 'organized', 'zebra', '--registry'));
            tc.verifyError(@() uvm('search'), 'uvm:badArgs');
        end

        function parseGithubSearch(tc)
            items = struct('full_name', {'someone/BrewerMap-fork', 'DrosteEffect/BrewerMap'}, ...
                'clone_url', {'https://github.com/someone/BrewerMap-fork.git', 'https://github.com/DrosteEffect/BrewerMap.git'}, ...
                'stargazers_count', {500, 138}, ...
                'description', {[], 'ColorBrewer   colormaps'});
            results = uvm.internal.parseSearchResults('github', struct('items', items), 'brewermap');
            % The exact name match comes first, even with fewer stars.
            tc.verifyEqual({results.name}, {'DrosteEffect/BrewerMap', 'someone/BrewerMap-fork'});
            tc.verifyEqual(results(1).add, 'uvm add https://github.com/DrosteEffect/BrewerMap.git');
            tc.verifyEqual(results(1).description, 'ColorBrewer colormaps');
            tc.verifyEqual(results(2).description, '');
            tc.verifyEqual(results(1).stars, 138);
        end

        function parseFileExchangeSearch(tc)
            items = struct('title', {'export_fig', 'Other'}, ...
                'url', {'https://www.mathworks.com/matlabcentral/fileexchange/23629-export_fig', 'https://example.com'});
            results = uvm.internal.parseSearchResults('fex', struct('items', items), 'export_fig');
            tc.verifyEqual({results.name}, {'export_fig', 'Other'});
            tc.verifyEmpty(results(1).add);
            tc.verifyTrue(isnan(results(1).stars));
            tc.verifyEmpty(uvm.internal.parseSearchResults('fex', struct('items', []), 'x'));
        end

        function searchGithubLive(tc)
            lastwarn('');
            results = uvm('search', 'export_fig', '--github', '--limit', '5');
            [~, id] = lastwarn;
            tc.assumeNotEqual(id, 'uvm:searchFailed', 'GitHub is not reachable or rate-limited.');
            tc.verifyLessThanOrEqual(numel(results), 5);
            tc.verifyTrue(any(strcmp({results.name}, 'altmany/export_fig')));
        end

        function buildZipIsSelfContained(tc)
            uvm add lib_b --quiet
            writeFile('proj_fn.m', sprintf('function s = proj_fn()\ns = lib_b_hello();\nend\n'));
            artifact = tc.verifyWarning(@() uvm('build', '--quiet'), 'uvm:noLicense');   % lib_b has none
            tc.verifyEqual(artifact, fullfile(tc.Project, 'dist', 'project-0.1.0.zip'));

            bundle = unzipBundle(tc, artifact, 'project-0.1.0');
            for f = {'setup_project.m', 'THIRD_PARTY_LICENSES.md', 'proj_fn.m', 'uvm.json', 'uvm.lock', ...
                    fullfile('uvm_packages', 'lib_a', 'lib_a_version.m'), fullfile('uvm_packages', 'lib_b', 'lib_b_hello.m')}
                tc.verifyTrue(isfile(fullfile(bundle, f{1})), f{1});
            end
            tc.verifyFalse(isfolder(fullfile(bundle, '.uvm')));
            report = fileread(fullfile(bundle, 'THIRD_PARTY_LICENSES.md'));
            tc.verifyTrue(contains(report, '| lib_a | 1.1.0 |') && contains(report, 'MIT (LICENSE)'));
            tc.verifyTrue(contains(report, '| lib_b | 0.2.0 |') && contains(report, 'none found'));

            % The bundle works without uvm.
            uvm deactivate --quiet
            tc.verifyEqual(exist('lib_b_hello', 'file'), 0);
            savedPath = path;
            tc.addTeardown(@() path(savedPath));
            addpath(bundle);
            setup_project();
            tc.verifyEqual(proj_fn(), 'b uses 1.1.0');
            setup_project('remove');
            tc.verifyEqual(exist('lib_b_hello', 'file'), 0);

            % A second build does not include the first one.
            artifact = tc.verifyWarning(@() uvm('build', '--quiet'), 'uvm:noLicense');
            bundle = unzipBundle(tc, artifact, 'project-0.1.0');
            tc.verifyFalse(isfolder(fullfile(bundle, 'dist')));
        end

        function buildRespectsGitignore(tc)
            uvm add lib_a --quiet
            uvm.internal.git('init', '--quiet', tc.Project);
            writeFile('.gitignore', sprintf('secret.txt\n'));
            writeFile('secret.txt', 'password');
            writeFile('notes.txt', 'keep me');
            artifact = uvm('build', '--quiet');
            bundle = unzipBundle(tc, artifact, 'project-0.1.0');
            tc.verifyTrue(isfile(fullfile(bundle, 'notes.txt')));
            tc.verifyTrue(isfile(fullfile(bundle, '.gitignore')));
            tc.verifyFalse(isfile(fullfile(bundle, 'secret.txt')));
        end

        function buildWarnsAboutCopyleft(tc)
            uvm add nested --quiet
            tc.verifyWarning(@() uvm('build', '--output', 'out', '--quiet'), 'uvm:copyleft');
            tc.verifyTrue(isfile(fullfile(tc.Project, 'out', 'project-0.1.0.zip')));
        end

        function buildToolbox(tc)
            uvm add lib_a --quiet
            m = jsondecode(fileread('uvm.json'));
            m.description = 'Example toolbox built by the tests';
            uvm.internal.writeManifest('uvm.json', m);
            uvm sync --quiet

            artifact = uvm('build', '--toolbox', '--quiet');
            tc.verifyEqual(artifact, fullfile(tc.Project, 'dist', 'project-0.1.0.mltbx'));
            tc.verifyEqual(char(matlab.addons.toolbox.toolboxVersion(artifact)), '0.1.0');
            tc.verifyTrue(any(contains(zipEntries(tc, artifact), 'uvm_packages/lib_a/lib_a_version.m')));

            artifact = uvm('build', '--toolbox', '--no-deps', '--output', 'nodeps', '--quiet');
            entries = zipEntries(tc, artifact);
            tc.verifyFalse(any(contains(entries, 'uvm_packages/')));
            tc.verifyTrue(any(contains(entries, 'THIRD_PARTY_LICENSES.md')));
        end

        function updateOnePackageOrAll(tc)
            a = tc.copyRepo(tc.Repos.a, 'moving_a');
            c = tc.copyRepo(tc.Repos.c, 'moving_c');
            uvm('add', a, '--version', '^1.0', '--name', 'moving_a', '--quiet');
            uvm('add', c, '--name', 'moving_c', '--quiet');
            before = uvm('list');

            % Both upstreams move on.
            writeFile(fullfile(a, 'lib_a_version.m'), sprintf('function v = lib_a_version()\nv = ''1.2.0'';\nend\n'));
            commitAll(a);
            gitIn(a, 'tag', 'v1.2.0');
            writeFile(fullfile(c, 'src', 'lib_c_hello.m'), sprintf('function s = lib_c_hello()\ns = ''c2'';\nend\n'));
            commitAll(c);

            changes = uvm('update', 'moving_a', '--quiet');
            moved = changes(strcmp({changes.change}, 'updated'));
            tc.verifyEqual({moved.name}, {'moving_a'});
            tc.verifyEqual({moved.from, moved.to}, {'1.1.0', '1.2.0'});
            after = uvm('list');
            tc.verifyEqual(after(strcmp({after.name}, 'moving_c')).commit, before(strcmp({before.name}, 'moving_c')).commit);
            tc.verifyEqual(lib_a_version(), '1.2.0');

            uvm update --quiet
            tc.verifyEqual(lib_c_hello(), 'c2');
            changes = uvm('update', 'moving_a', '--quiet');
            tc.verifyTrue(all(strcmp({changes.change}, 'unchanged')));
            tc.verifyError(@() uvm('update', 'nope', '--quiet'), 'uvm:notADependency');
        end

        function outdatedShowsWantedAndLatest(tc)
            a = tc.copyRepo(tc.Repos.a, 'moving_a');
            uvm('add', a, '--version', '~1.0', '--name', 'moving_a', '--quiet');
            uvm add lib_a --quiet
            rows = uvm('outdated');
            % ~1.0 keeps moving_a at 1.0.x although 2.0.0 exists; lib_a is current.
            tc.verifyEqual({rows.name}, {'moving_a'});
            tc.verifyEqual({rows.current, rows.wanted, rows.latest}, {'1.0.0', '1.0.0', '2.0.0'});

            writeFile(fullfile(a, 'lib_a_version.m'), sprintf('function v = lib_a_version()\nv = ''1.0.1'';\nend\n'));
            commitAll(a);
            gitIn(a, 'tag', 'v1.0.1');
            rows = uvm('outdated');
            tc.verifyEqual({rows.current, rows.wanted, rows.latest}, {'1.0.0', '1.0.1', '2.0.0'});
            packages = uvm('list');
            tc.verifyEqual(packages(strcmp({packages.name}, 'moving_a')).version, '1.0.0');
        end

        function whereAndListPaths(tc)
            uvm add lib_a --quiet
            folder = uvm('where', 'lib_a');
            packages = uvm('list');
            tc.verifyEqual(folder, fullfile(getenv('UVM_HOME'), 'pkgs', 'lib_a', packages.commit(1:12)));
            tc.verifyTrue(isfile(fullfile(folder, 'lib_a_version.m')));
            tc.verifyEqual(packages.path, folder);
            tc.verifyError(@() uvm('where', 'nope'), 'uvm:notADependency');
        end

        function editableFolder(tc)
            lib = fullfile(fileparts(tc.Project), 'mylib');
            mkdir(lib);
            writeFile(fullfile(lib, 'uvm.json'), '{"name": "mylib", "version": "0.3.0", "dependencies": {"lib_a": "^1.0"}}');
            writeFile(fullfile(lib, 'mylib_fn.m'), sprintf('function s = mylib_fn()\ns = ''v1'';\nend\n'));

            uvm add ../mylib --editable --quiet
            m = jsondecode(fileread('uvm.json'));
            tc.verifyEqual(m.dependencies.mylib, struct('path', '../mylib'));
            tc.verifyEqual(mylib_fn(), 'v1');
            tc.verifyEqual(lib_a_version(), '1.1.0');   % its own dependencies are resolved too
            tc.verifyEqual(uvm('where', 'mylib'), lib);  % used in place, not copied

            % Edits show up without syncing.
            writeFile(fullfile(lib, 'mylib_fn.m'), sprintf('function s = mylib_fn()\ns = ''v2'';\nend\n'));
            clear mylib_fn   % file timestamps can be equal within one second
            tc.verifyEqual(mylib_fn(), 'v2');

            packages = uvm('list');
            local = packages(strcmp({packages.name}, 'mylib'));
            tc.verifyEqual({local.kind, local.source, local.version}, {'path', '../mylib', '0.3.0'});
            tc.verifyError(@() uvm('add', 'nowhere', '--editable', '--quiet'), 'uvm:badArgs');
        end

        function editableFolderOverridesDependency(tc)
            uvm add lib_b --quiet                % lib_b needs lib_a ^1.1
            % The fixture's working tree of lib_a is at 2.0.0 and has no uvm.json version.
            tc.verifyWarning(@() uvm('add', tc.Repos.a, '--editable', '--name', 'lib_a', '--quiet'), 'uvm:pathVersion');
            tc.verifyEqual(lib_a_version(), '2.0.0');
            packages = uvm('list');
            tc.verifyEqual(packages(strcmp({packages.name}, 'lib_a')).kind, 'path');
        end

        function pathDependencyOnlyInProjects(tc)
            lib = fullfile(fileparts(tc.Project), 'badlib');
            mkdir(lib);
            writeFile(fullfile(lib, 'uvm.json'), '{"name": "badlib", "dependencies": {"x": {"path": "../x"}}}');
            tc.verifyError(@() uvm('add', lib, '--editable', '--quiet'), 'uvm:badManifest');
        end

        function guessesCodeFolder(tc)
            uvm('add', tc.Repos.srcrepo, '--quiet');
            tc.verifyEqual(src_fn(), 'src');
            packages = uvm('list');
            tc.verifyEqual(packages.paths, {'src'});
        end

        function cachePrune(tc)
            uvm add lib_a --quiet                     % 2.0.0
            old = uvm('where', 'lib_a');
            other = fullfile(fileparts(tc.Project), 'other');
            mkdir(other);
            cd(other);
            uvm init --quiet
            uvm add clash --quiet
            clashFolder = uvm('where', 'clash');
            cd(tc.Project);

            uvm add lib_a@~1.0 --quiet                % 1.0.0; 2.0.0 is now unused
            current = uvm('where', 'lib_a');
            preview = uvm('cache', 'prune', '--dry-run');
            tc.verifyEqual({preview.folder}, {old});
            tc.verifyTrue(isfolder(old));

            rmdir(other, 's');                        % a project that is gone frees its packages
            removed = uvm('cache', 'prune', '--quiet');
            tc.verifyTrue(all(ismember({old, clashFolder}, {removed.folder})));
            tc.verifyFalse(isfolder(old));
            tc.verifyFalse(isfolder(clashFolder));
            tc.verifyTrue(isfolder(current));
            tc.verifyTrue(isfolder(uvm.internal.mirrorDir(tc.Repos.a)));
            tc.verifyTrue(isfolder(uvm.internal.mirrorDir(tc.Repos.registry)));
            tc.verifyFalse(isfolder(uvm.internal.mirrorDir(tc.Repos.clash)));
            tc.verifyEmpty(uvm('cache', 'prune', '--quiet'));
        end

        function tabCompletion(tc)
            file = fullfile(fileparts(which('uvm')), 'functionSignatures.json');
            messages = evalc('validateFunctionSignaturesJSON(file)');
            tc.verifyTrue(contains(messages, 'without producing any messages'), messages);
            uvm add lib_a --quiet
            tc.verifyEqual(uvm.internal.complete('locked'), {'lib_a'});
            tc.verifyTrue(all(ismember({'lib_a', 'lib_b', 'nested'}, uvm.internal.complete('available'))));
            tc.verifyEqual(uvm.internal.complete('registries'), {'test'});
            tc.verifyTrue(ismember('getting_started', uvm.internal.complete('docs')));
            tc.verifyEmpty(uvm.internal.complete('nonsense'));
        end

        function addFallsBackToGithub(tc)
            % Not in the test registry: batch mode lists GitHub matches instead of prompting.
            lastwarn('');
            try
                uvm('add', 'export_fig', '--quiet');
                tc.verifyFail('Expected an error.');
            catch err
                [~, id] = lastwarn;
                tc.assumeNotEqual(id, 'uvm:searchFailed', 'GitHub is not reachable or rate-limited.');
                tc.verifyEqual(err.identifier, 'uvm:unknownPackage');
                tc.verifyTrue(contains(err.message, 'altmany/export_fig'), err.message);
            end
            m = jsondecode(fileread('uvm.json'));
            tc.verifyFalse(isfield(m.dependencies, 'export_fig'));

            uvm add export_fig --yes --quiet
            m = jsondecode(fileread('uvm.json'));
            tc.verifyTrue(contains(m.dependencies.export_fig.git, 'altmany/export_fig'));
            tc.verifyTrue(startsWith(m.dependencies.export_fig.version, '^'));
            tc.verifyEqual(exist('export_fig', 'file'), 2);
        end

        function outputShowsChangesAndAlignedTables(tc)
            out = evalc('uvm add lib_b');
            for expected = {'Resolved 2 packages in', ' + lib_a 1.1.0', ' + lib_b 0.2.0', 'Activated'}
                tc.verifyTrue(contains(out, expected{1}), out);
            end
            tc.verifyFalse(contains(out, '<a href'), 'matlab -batch output must stay plain');

            out = evalc('uvm add lib_a@^1.1');
            tc.verifyFalse(contains(out, ' + '), out);   % nothing changed, so no change lines

            lines = splitlines(strtrim(evalc('uvm list')));
            header = strfind(lines{1}, 'Version');
            tc.verifyEqual(strfind(lines{2}, '1.1.0'), header, 'columns line up');
            tc.verifyEqual(uvm.internal.style('link', 'text', 'disp(1)'), 'text');
        end

        function unknownPackage(tc)
            tc.verifyError(@() uvm('add', 'nope', '--quiet'), 'uvm:unknownPackage');
        end

        function startupHook(tc)
            file = fullfile(tc.Project, 'startup_test.m');
            writeFile(file, sprintf('disp(''mine'');\n'));
            uvm('setup', '--file', file, '--quiet');
            uvm('setup', '--file', file, '--quiet');
            text = fileread(file);
            tc.verifyEqual(numel(strfind(text, '% >>> uvm >>>')), 1);
            tc.verifyTrue(startsWith(text, 'disp(''mine'');'));

            uvm add lib_a --quiet
            uvm deactivate --quiet
            run(file);
            tc.verifyEqual(lib_a_version(), '2.0.0');

            uvm('setup', '--remove', '--file', file, '--quiet');
            tc.verifyEqual(fileread(file), sprintf('disp(''mine'');\n'));
        end
    end

    methods (Test, TestTags = {'Unit'})
        function versionConstraints(tc)
            ok = @(v, c) uvm.internal.versionSatisfies(v, c);
            tc.verifyTrue(ok([1 4 0], '^1.2'));
            tc.verifyFalse(ok([2 0 0], '^1.2'));
            tc.verifyFalse(ok([1 1 9], '1.2'));
            tc.verifyTrue(ok([0 2 5], '^0.2.3'));
            tc.verifyFalse(ok([0 3 0], '^0.2.3'));
            tc.verifyFalse(ok([0 0 4], '^0.0.3'));
            tc.verifyTrue(ok([1 2 9], '~1.2.3'));
            tc.verifyFalse(ok([1 3 0], '~1.2.3'));
            tc.verifyTrue(ok([1 9 0], '~1'));
            tc.verifyTrue(ok([1 5 0], '>=1.2, <1.8'));
            tc.verifyFalse(ok([1 8 0], '>=1.2, <1.8'));
            tc.verifyTrue(ok([3 0 0], '*'));
            tc.verifyTrue(ok([1 4 1], '=1.4.1'));
            tc.verifyError(@() ok([1 0 0], '^banana'), 'uvm:badConstraint');
        end

        function versionParsing(tc)
            [v, n] = uvm.internal.versionParse('v1.2');
            tc.verifyEqual(v, [1 2 0]);
            tc.verifyEqual(n, 2);
            tc.verifyEmpty(uvm.internal.versionParse('v2.0.0-rc1'));
            tc.verifyEmpty(uvm.internal.versionParse('latest'));
        end

        function releaseConstraints(tc)
            ok = @(r, c) uvm.internal.releaseSatisfies(r, c);
            tc.verifyTrue(ok('2024a', '>=R2023a'));
            tc.verifyFalse(ok('2023a', '>=R2023b'));
            tc.verifyTrue(ok('2023b', 'R2023b'));
            tc.verifyFalse(ok('2025a', '>=R2022b, <R2025a'));
            tc.verifyTrue(ok('2024b', ''));
        end
    end

    methods (Access = private)
        function copy = copyRepo(tc, repo, name)
            % A per-test copy of a fixture repository that the test may change.
            copy = fullfile(fileparts(tc.Project), name);
            copyfile(repo, copy);
        end

        function repo = newRepo(tc, name)
            repo = fullfile(tc.Fixtures, name);
            mkdir(repo);
            gitIn(repo, 'init', '--quiet', '-b', 'main');
        end
    end
end

function gitIn(repo, varargin)
    uvm.internal.git('-C', repo, '-c', 'user.name=uvm test', '-c', 'user.email=test@example.com', varargin{:});
end

function commitAll(repo)
    gitIn(repo, 'add', '-A');
    gitIn(repo, 'commit', '--quiet', '-m', 'update');
end

function bundle = unzipBundle(tc, artifact, name)
    out = tempname;
    tc.addTeardown(@() rmdir(out, 's'));
    unzip(artifact, out);
    bundle = fullfile(out, name);
end

function entries = zipEntries(tc, archive)
%ZIPENTRIES  Files inside a zip-based archive such as .mltbx, with '/' separators.
    out = tempname;
    tc.addTeardown(@() rmdir(out, 's'));
    entries = strrep(unzip(archive, out), filesep, '/');
end

function closeIfOpen(proj)
    if proj.isLoaded
        close(proj);
    end
end

function writeFile(file, text)
    fid = fopen(file, 'w');
    fwrite(fid, text, 'char');
    fclose(fid);
end
