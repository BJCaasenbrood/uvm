function varargout = uvm(command, varargin)
%UVM  Project and package manager for MATLAB.
%
%   Projects
%     uvm init [--name NAME] [--project]  Create uvm.json in the current folder
%     uvm add NAME[@SPEC]            Add a dependency from a registry, e.g. uvm add signal_utils@^1.2
%     uvm add URL [--tag T | --branch B | --rev R | --version SPEC] [--name NAME]
%                                    Add a dependency straight from a git repository
%     uvm add FOLDER --editable      Use a local folder in place, so edits show up at once
%                                    A name no registry knows is looked up on GitHub;
%                                    --yes takes the best match without asking
%     uvm remove NAME                Remove a dependency
%     uvm update [NAME ...]          Move packages (default: all) to the newest allowed versions
%     uvm outdated                   Show packages with newer versions available
%     uvm where NAME                 Show the folder a package is installed in
%     uvm search QUERY [--registry] [--github] [--fex] [--limit N]
%                                    Search registries, GitHub and the File Exchange;
%                                    R = uvm("search", QUERY) returns the results
%     uvm lock [--upgrade]           Resolve dependencies and write uvm.lock
%     uvm sync [--upgrade | --frozen]  Lock if needed, install, and activate the project
%     uvm list [--paths]             Show locked packages; P = uvm("list") returns them
%     uvm run SCRIPT [--frozen]      Sync, then run SCRIPT in the base workspace
%     uvm test [FOLDER] [--frozen] [--junit FILE]
%                                    Sync, then run the tests (default: the tests folder)
%     uvm build [--toolbox] [--no-deps] [--frozen] [--output DIR]
%                                    Bundle the project and its packages as a zip (with a
%                                    setup script) or a .mltbx toolbox, for people without uvm
%     uvm activate [FOLDER]          Put the project's packages on the path
%     uvm deactivate                 Take them off again
%     uvm project [--remove]         Sync and activate whenever the MATLAB project opens
%
%   --frozen never changes uvm.lock and fails if it does not match uvm.json;
%   use it in CI, e.g.  matlab -batch "uvm test --frozen --junit results.xml"
%
%   Configuration
%     uvm registry add NAME URL      Register a package index (a git repo with index.json)
%     uvm registry remove NAME
%     uvm registry list
%     uvm cache dir | clean | prune [--dry-run]
%                                    Show the cache, empty it, or delete what no project uses
%     uvm self version | update [REF] | uninstall
%                                    Manage uvm itself (update: newest release, or REF)
%     uvm setup [--remove] [--file F]  Add the startup.m hook that activates projects
%     uvm doc [PAGE]                 Open the documentation
%     uvm version                    Show the uvm and git versions
%
%   Any command accepts --quiet to suppress progress messages.
%
%   Version specs: ^1.2 (>=1.2.0 <2.0.0, also the meaning of a bare 1.2),
%   ~1.2 (>=1.2.0 <1.3.0), >=1.0, <2, =1.4.1, * and comma-separated
%   combinations such as ">=1.2, <1.8".
%
%   Packages and registries are plain git repositories, so a git server at
%   work (GitLab, Bitbucket, Gitea, ...) is all the infrastructure needed.
%   Set the UVM_HOME environment variable to move the cache and config away
%   from ~/.uvm.
%
%   Documentation: <a href="matlab:uvm doc">uvm doc</a>, or
%   <a href="matlab:uvm doc getting_started">Getting Started</a>.

    if nargin < 1
        help uvm
        return
    end
    command = char(command);
    args = cellfun(@char, varargin, 'UniformOutput', false);
    quiet = any(strcmp(args, '--quiet'));
    args(strcmp(args, '--quiet')) = [];
    previousQuiet = uvm.internal.say('quiet', quiet);
    restoreQuiet = onCleanup(@() uvm.internal.say('quiet', previousQuiet));

    switch command
        case 'init'
            cmdInit(args);
        case 'add'
            cmdAdd(args);
        case 'remove'
            cmdRemove(args);
        case 'update'
            changes = cmdUpdate(args);
            if nargout > 0
                varargout{1} = changes;
            end
        case 'outdated'
            rows = cmdOutdated(nargout > 0 || quiet);
            if nargout > 0
                varargout{1} = rows;
            end
        case 'where'
            folder = cmdWhere(args, nargout > 0);
            if nargout > 0
                varargout{1} = folder;
            end
        case 'search'
            results = cmdSearch(args, nargout > 0 || quiet);
            if nargout > 0
                varargout{1} = results;
            end
        case 'lock'
            opts = uvm.internal.parseArgs(args, {'--upgrade'}, {});
            uvm.internal.lockProject(uvm.internal.loadProject(pwd), opts.upgrade, true, false);
        case 'sync'
            opts = uvm.internal.parseArgs(args, {'--upgrade', '--frozen'}, {});
            if opts.upgrade && opts.frozen
                error('uvm:badArgs', '--upgrade and --frozen cannot be combined.');
            end
            uvm.internal.syncProject(uvm.internal.loadProject(pwd), opts.upgrade, opts.frozen);
        case 'list'
            packages = cmdList(args, nargout > 0);
            if nargout > 0
                varargout{1} = packages;
            end
        case 'run'
            cmdRun(args);
        case 'build'
            artifact = cmdBuild(args);
            if nargout > 0
                varargout{1} = artifact;
            end
        case 'test'
            results = cmdTest(args);
            if nargout > 0
                varargout{1} = results;
            elseif any([results.Failed]) || any([results.Incomplete])
                % An error makes "matlab -batch" exit with a non-zero status for CI.
                error('uvm:testsFailed', '%d of %d tests did not pass.', ...
                    nnz([results.Failed] | [results.Incomplete]), numel(results));
            end
        case 'project'
            opts = uvm.internal.parseArgs(args, {'--remove'}, {});
            project = uvm.internal.loadProject(pwd);
            uvm.internal.connectMatlabProject(project, opts.remove);
            if ~opts.remove
                uvm.internal.syncProject(project, false, false);
            end
        case 'activate'
            cmdActivate(args, quiet);
        case 'deactivate'
            uvm.internal.deactivate(true);
        case 'registry'
            registries = cmdRegistry(args, nargout > 0);
            if nargout > 0
                varargout{1} = registries;
            end
        case 'cache'
            folder = cmdCache(args, nargout > 0);
            if nargout > 0
                varargout{1} = folder;
            end
        case 'self'
            info = cmdSelf(args, nargout > 0);
            if nargout > 0
                varargout{1} = info;
            end
        case 'setup'
            opts = uvm.internal.parseArgs(args, {'--remove'}, {'--file'});
            file = uvm.internal.setupStartup(opts.file, opts.remove);
            if nargout > 0
                varargout{1} = file;
            end
        case 'doc'
            cmdDoc(args);
        case 'version'
            if nargout > 0
                varargout{1} = uvm.internal.toolVersion();
            else
                fprintf('uvm %s\n', uvm.internal.toolVersion());
                [gitVersion, status] = uvm.internal.git('--version');
                if status == 0
                    fprintf('%s\n', strtrim(gitVersion));
                else
                    fprintf('git not found; install it and make sure it is on the PATH.\n');
                end
            end
        case {'help', '--help', '-h'}
            help uvm
        otherwise
            error('uvm:unknownCommand', 'Unknown command "%s". Run "help uvm" for usage.', command);
    end
end

function cmdInit(args)
    opts = uvm.internal.parseArgs(args, {'--project'}, {'--name'});
    root = pwd;
    file = fullfile(root, 'uvm.json');
    if isfile(file)
        error('uvm:projectExists', 'uvm.json already exists in %s.', root);
    end
    name = opts.name;
    if isempty(name)
        [~, folderName] = fileparts(root);
        name = matlab.lang.makeValidName(folderName);
    end
    manifest = struct('name', name, 'version', '0.1.0', ...
        'matlab', ['>=R' version('-release')], 'toolboxes', {{}}, ...
        'paths', {{'.'}}, 'dependencies', struct());
    uvm.internal.writeManifest(file, manifest);
    uvm.internal.say('Initialized project "%s" in %s', name, root);
    if opts.project
        project = uvm.internal.loadProject(root);
        uvm.internal.connectMatlabProject(project, false);
        uvm.internal.syncProject(project, false, false);
    end
end

function cmdAdd(args)
    [opts, positional] = uvm.internal.parseArgs(args, {'--editable', '--yes'}, ...
        {'--tag', '--branch', '--rev', '--version', '--name'});
    if numel(positional) ~= 1
        error('uvm:badArgs', ['Usage: uvm add NAME[@SPEC]  or  uvm add URL [--tag T | --branch B | --rev R]' ...
            '  or  uvm add FOLDER --editable']);
    end
    target = positional{1};
    project = uvm.internal.loadProject(pwd);

    pins = {'tag', 'branch', 'rev'};
    given = pins(~cellfun(@(p) isempty(opts.(p)), pins));
    if numel(given) > 1
        error('uvm:badArgs', 'Use only one of --tag, --branch and --rev.');
    end

    % autoSpec: no version given, so pin to ^<resolved version> afterwards.
    autoSpec = false;
    if opts.editable
        if ~isfolder(target)
            error('uvm:badArgs', '--editable needs a local folder; "%s" is not one.', target);
        end
        if ~isempty(given) || ~isempty(opts.version)
            error('uvm:badArgs', 'A local folder has no versions, so --tag, --branch, --rev and --version do not apply.');
        end
        folder = uvm.internal.absoluteSource(target, pwd);
        name = opts.name;
        if isempty(name)
            name = folderPackageName(folder);
        end
        spec = struct('path', relativePath(folder, project.root));
    elseif isGitSource(target)
        url = uvm.internal.absoluteSource(target, pwd);
        name = opts.name;
        if isempty(name)
            name = nameFromUrl(url);
        end
        spec = struct('git', url);
        if ~isempty(given)
            spec.(given{1}) = opts.(given{1});
        elseif ~isempty(opts.version)
            spec.version = opts.version;
        else
            mirrorDir = uvm.internal.mirror(url, [], true);
            if isempty(uvm.internal.listTags(mirrorDir))
                % Without version tags the best we can do is follow the default branch.
                spec.branch = uvm.internal.defaultBranch(mirrorDir);
            else
                autoSpec = true;
            end
        end
    else
        [name, spec] = strtok(target, '@');
        spec = strtrim(spec(2:end));
        if ~isvarname(name)
            error('uvm:badArgs', '"%s" is neither a package name (letters, digits, _) nor a git URL.', target);
        end
        if ~isempty(given)
            error('uvm:badArgs', '--%s only applies to git URLs.', given{1});
        end
        if ~isempty(opts.version)
            spec = opts.version;
        end
        if isempty(spec)
            spec = '*';
            autoSpec = true;
        end
    end
    if ~isvarname(name)
        error('uvm:badArgs', '"%s" is not a valid package name; pass --name.', name);
    end

    manifestBackup = fileread(project.manifestFile);
    before = uvm.internal.readLock(project.lockFile);
    lockBackup = '';
    if isfile(project.lockFile)
        lockBackup = fileread(project.lockFile);
    end
    try
        project = setDependency(project, name, spec);
        lock = uvm.internal.lockProject(project, false, false, false);
        if autoSpec
            package = lock.packages(strcmp({lock.packages.name}, name));
            if strcmp(package.kind, 'semver') && ~isempty(package.version)
                constraint = ['^' package.version];
                if isstruct(spec)
                    spec.version = constraint;
                else
                    spec = constraint;
                end
                project = setDependency(project, name, spec);
                lock.requires = project.manifest.dependencies;
                uvm.internal.writeLock(project.lockFile, lock);
            end
        end
        uvm.internal.syncProject(project, false, false, before);
    catch err
        restoreFile(project.manifestFile, manifestBackup);
        restoreFile(project.lockFile, lockBackup);
        if ~isstruct(spec) && strcmp(err.identifier, 'uvm:unknownPackage') && startsWith(err.message, ['"' name '"'])
            % No registry knows the name: look for a MATLAB repository of that name on GitHub.
            url = findOnGithub(name, opts.yes);
            fallback = {url, '--name', name};
            if ~autoSpec
                fallback = [fallback, {'--version', spec}];
            end
            cmdAdd(fallback);
            return
        end
        rethrow(err);
    end
end

function url = findOnGithub(name, yes)
%FINDONGITHUB  Git URL of the GitHub repository the user means by NAME.
%   Exact name matches come first. Interactive sessions get to choose; with
%   --yes the first match is taken; otherwise the matches are listed.
    noRegistries = uvm.internal.toStructArray([], {'name', 'url'});
    [results, failed] = uvm.internal.search(name, {'github'}, 5, noRegistries);
    if isempty(results)
        reason = 'no MATLAB repository on GitHub matches it either';
        if ~isempty(failed)
            reason = 'and GitHub could not be searched (see the warning above)';
        end
        error('uvm:unknownPackage', '"%s" is not in any registry, %s.', name, reason);
    end
    lines = cell(numel(results), 1);
    for i = 1:numel(results)
        lines{i} = sprintf('  %d) %s  (%d stars)  %s', i, results(i).name, results(i).stars, ...
            shorten(results(i).description, 60));
    end
    if yes
        choice = 1;
    elseif ~batchStartupOptionUsed
        fprintf('"%s" is not in any registry. Matching MATLAB repositories on GitHub:\n%s\n', name, strjoin(lines, newline));
        reply = strtrim(input(sprintf('Install which one? [1-%d, Enter to cancel] ', numel(results)), 's'));
        choice = str2double(reply);
        if isempty(reply) || ~(choice >= 1 && choice <= numel(results) && choice == round(choice))
            error('uvm:cancelled', 'Cancelled; nothing was added.');
        end
    else
        commands = arrayfun(@(r) sprintf('  uvm add %s --name %s', r.url, name), results, 'UniformOutput', false);
        error('uvm:unknownPackage', ['"%s" is not in any registry. Matching MATLAB repositories on GitHub:\n%s\n' ...
            'Add one with:\n%s\nor run "uvm add %s --yes" to take the first.'], ...
            name, strjoin(lines, newline), strjoin(commands, newline), name);
    end
    uvm.internal.say('Using %s from GitHub', results(choice).name);
    url = results(choice).url;
end

function cmdRemove(args)
    [~, positional] = uvm.internal.parseArgs(args, {}, {});
    if numel(positional) ~= 1
        error('uvm:badArgs', 'Usage: uvm remove NAME');
    end
    name = positional{1};
    project = uvm.internal.loadProject(pwd);
    raw = project.raw;
    if ~isfield(raw, 'dependencies') || ~isstruct(raw.dependencies) || ~isfield(raw.dependencies, name)
        error('uvm:notADependency', '"%s" is not a dependency of this project.', name);
    end
    raw.dependencies = rmfield(raw.dependencies, name);
    uvm.internal.writeManifest(project.manifestFile, raw);
    uvm.internal.syncProject(uvm.internal.loadProject(project.root), false, false);
end

function changes = cmdUpdate(args)
    [~, names] = uvm.internal.parseArgs(args, {}, {});
    project = uvm.internal.loadProject(pwd);
    before = uvm.internal.readLock(project.lockFile);
    if isempty(names)
        lock = uvm.internal.resolve(project, before, true);
    else
        if isempty(before)
            error('uvm:notLocked', 'No uvm.lock yet. Run "%s" first.', uvm.internal.style('command', 'uvm sync'));
        end
        unknown = setdiff(names, {before.packages.name});
        if ~isempty(unknown)
            error('uvm:notADependency', '%s is not a package of this project (it has: %s).', ...
                strjoin(unknown, ', '), strjoin({before.packages.name}, ', '));
        end
        % Only the named packages are unlocked; whatever they now need may move too.
        lock = uvm.internal.resolve(project, before, false, names);
    end
    uvm.internal.writeLock(project.lockFile, lock);
    uvm.internal.install(project, lock);
    changes = uvm.internal.printChanges(before, lock);
    if all(strcmp({changes.change}, 'unchanged'))
        if isempty(names)
            uvm.internal.say('Everything is up to date.');
        end
        for c = changes(ismember({changes.name}, names))
            uvm.internal.say('%s is up to date (%s)', c.name, c.to);
        end
    end
    uvm.internal.checkEnvironment(project, lock);
    uvm.internal.activate(project.root);
end

function rows = cmdOutdated(returnOnly)
    project = uvm.internal.loadProject(pwd);
    current = uvm.internal.readLock(project.lockFile);
    if isempty(current)
        error('uvm:notLocked', 'No uvm.lock yet. Run "%s" first.', uvm.internal.style('command', 'uvm sync'));
    end
    wanted = uvm.internal.resolve(project, current, true);   % what "uvm update" would pick; not saved
    rows = struct('name', {}, 'current', {}, 'wanted', {}, 'latest', {});
    for p = current.packages(:)'
        w = wanted.packages(strcmp({wanted.packages.name}, p.name));
        if strcmp(p.kind, 'path') || isempty(w)
            continue
        end
        latest = uvm.internal.versionLabel(w);
        if ~isempty(p.version) && any(strcmp(p.kind, {'semver', 'tag'}))
            tags = uvm.internal.listTags(uvm.internal.mirrorDir(p.source));
            if ~isempty(tags)
                newest = sortrows(vertcat(tags.version));
                latest = sprintf('%d.%d.%d', newest(end, :));
            end
        end
        if strcmp(w.commit, p.commit) && strcmp(latest, uvm.internal.versionLabel(p))
            continue
        end
        rows(end + 1) = struct('name', p.name, 'current', uvm.internal.versionLabel(p), ...
            'wanted', uvm.internal.versionLabel(w), 'latest', latest); %#ok<AGROW>
    end
    if returnOnly
        return
    end
    if isempty(rows)
        fprintf('All packages are up to date.\n');
        return
    end
    printTable({'Package', 'Current', 'Wanted', 'Latest'}, ...
        [{rows.name}', {rows.current}', {rows.wanted}', {rows.latest}']);
    fprintf(['\nWanted is what "%s" installs within the constraints in uvm.json. To move to a\n' ...
        'newer Latest, widen the constraint, e.g. uvm add NAME@^4.\n'], uvm.internal.style('command', 'uvm update'));
end

function folder = cmdWhere(args, returnOnly)
    [~, positional] = uvm.internal.parseArgs(args, {}, {});
    if numel(positional) ~= 1
        error('uvm:badArgs', 'Usage: uvm where NAME');
    end
    project = uvm.internal.loadProject(pwd);
    lock = uvm.internal.readLock(project.lockFile);
    if isempty(lock)
        error('uvm:notLocked', 'No uvm.lock yet. Run "%s" first.', uvm.internal.style('command', 'uvm sync'));
    end
    p = lock.packages(strcmp({lock.packages.name}, positional{1}));
    if isempty(p)
        error('uvm:notADependency', '"%s" is not a package of this project.', positional{1});
    end
    folder = uvm.internal.packageDir(p, project.root);
    if returnOnly
        return
    end
    fprintf('%s\n', folder);
    if ~isfolder(folder)
        fprintf('(not installed yet; run "uvm sync")\n');
    end
end

function results = cmdSearch(args, returnOnly)
    [opts, positional] = uvm.internal.parseArgs(args, {'--registry', '--github', '--fex'}, {'--limit'});
    query = strtrim(strjoin(positional, ' '));
    if isempty(query)
        error('uvm:badArgs', 'Usage: uvm search QUERY [--registry] [--github] [--fex] [--limit N]');
    end
    sources = {'registry', 'github', 'fex'};
    chosen = sources([opts.registry, opts.github, opts.fex]);
    if isempty(chosen)
        chosen = sources;
    end
    limit = 10;
    if ~isempty(opts.limit)
        limit = str2double(opts.limit);
        if ~(isscalar(limit) && limit >= 1 && limit == round(limit))
            error('uvm:badArgs', '--limit must be a positive whole number.');
        end
    end

    % Registries of the project here (if any) come first, as when resolving.
    registries = uvm.internal.config().registries;
    root = uvm.internal.findRoot(pwd);
    if ~isempty(root)
        project = uvm.internal.loadProject(root);
        registries = [project.manifest.registries; registries];
    end
    if any(strcmp(chosen, 'registry')) && isempty(registries) && ~returnOnly
        fprintf('No registries configured; add one with "uvm registry add NAME URL".\n');
    end

    [results, failed] = uvm.internal.search(query, chosen, limit, registries);
    if returnOnly
        return
    end
    titles = struct('registry', 'Registries', 'github', 'GitHub (MATLAB repositories)', ...
        'fex', 'File Exchange');
    for s = chosen
        fprintf('\n%s\n', uvm.internal.style('bold', titles.(s{1})));
        found = results(strcmp({results.source}, s{1}));
        if any(strcmp(failed, s{1}))
            fprintf('  unavailable (see the warning above)\n');
        elseif isempty(found)
            fprintf('  no matches\n');
        end
        for r = found(:)'
            header = r.name;
            if ~isnan(r.stars)
                header = sprintf('%s  (%d stars)', header, r.stars);
            end
            if ~isempty(r.note)
                header = sprintf('%s  [%s]', header, r.note);
            end
            fprintf('  %s%s\n', uvm.internal.style('bold', r.name), header(numel(r.name) + 1:end));
            if ~isempty(r.description)
                fprintf('      %s\n', shorten(r.description, 90));
            end
            if isempty(r.add)
                page = uvm.internal.style('link', r.url, sprintf('web(''%s'', ''-browser'')', r.url));
                fprintf('      %s  (not installable with uvm yet)\n', page);
            else
                fprintf('      %s\n', uvm.internal.style('command', r.add));
            end
        end
    end
    fprintf('\n');
end

function s = shorten(s, width)
    if numel(s) > width
        s = [s(1:width - 3) '...'];
    end
end

function packages = cmdList(args, returnOnly)
    opts = uvm.internal.parseArgs(args, {'--paths'}, {});
    project = uvm.internal.loadProject(pwd);
    lock = uvm.internal.readLock(project.lockFile);
    if isempty(lock)
        error('uvm:notLocked', 'No uvm.lock yet. Run "%s" first.', uvm.internal.style('command', 'uvm sync'));
    end
    packages = lock.packages;
    folders = arrayfun(@(p) uvm.internal.packageDir(p, project.root), packages, 'UniformOutput', false);
    if isempty(packages)
        packages = cell2struct(cell(numel(fieldnames(packages)) + 1, 0), [fieldnames(packages); {'path'}], 1);
    else
        [packages.path] = folders{:};
    end
    if returnOnly
        return
    end
    if isempty(packages)
        fprintf('No dependencies.\n');
        return
    end
    last = 'Source';
    if opts.paths
        last = 'Path';
    end
    rows = cell(numel(packages), 4);
    links = cell(numel(packages), 1);
    for i = 1:numel(packages)
        p = packages(i);
        where = p.source;
        if opts.paths
            where = p.path;
        end
        rows(i, :) = {p.name, uvm.internal.versionLabel(p), p.commit(1:min(8, end)), where};
        if startsWith(p.source, 'https://')
            links{i} = sprintf('web(''%s'', ''-browser'')', regexprep(p.source, '\.git$', ''));
        end
    end
    printTable({'Package', 'Version', 'Commit', last}, rows, links);
end

function cmdRun(args)
    [opts, positional] = uvm.internal.parseArgs(args, {'--frozen'}, {});
    if numel(positional) ~= 1
        error('uvm:badArgs', 'Usage: uvm run SCRIPT [--frozen]');
    end
    script = positional{1};
    if ~isfile(script) && isfile([script '.m'])
        script = [script '.m'];
    end
    if ~isfile(script)
        error('uvm:noScript', 'Script "%s" not found.', positional{1});
    end
    script = uvm.internal.absoluteSource(script, pwd);
    uvm.internal.syncProject(uvm.internal.loadProject(pwd), false, opts.frozen);
    evalin('base', sprintf('run(''%s'');', strrep(script, '''', '''''')));
end

function artifact = cmdBuild(args)
    [opts, positional] = uvm.internal.parseArgs(args, {'--toolbox', '--no-deps', '--frozen'}, {'--output'});
    if ~isempty(positional)
        error('uvm:badArgs', 'Usage: uvm build [--toolbox] [--no-deps] [--frozen] [--output DIR]');
    end
    project = uvm.internal.loadProject(pwd);
    lock = uvm.internal.lockProject(project, false, false, opts.frozen);
    uvm.internal.install(project, lock);
    output = fullfile(project.root, 'dist');
    if ~isempty(opts.output)
        output = opts.output;
        if ~(startsWith(output, {'/', '\'}) || ~isempty(regexp(output, '^[A-Za-z]:', 'once')))
            output = fullfile(pwd, output);
        end
    end
    format = 'zip';
    if opts.toolbox
        format = 'toolbox';
    end
    artifact = uvm.internal.build(project, lock, format, output, ~opts.no_deps);
end

function results = cmdTest(args)
    [opts, positional] = uvm.internal.parseArgs(args, {'--frozen'}, {'--junit'});
    if numel(positional) > 1
        error('uvm:badArgs', 'Usage: uvm test [FOLDER] [--frozen] [--junit FILE]');
    end
    project = uvm.internal.loadProject(pwd);
    uvm.internal.syncProject(project, false, opts.frozen);
    target = '';
    if ~isempty(positional)
        target = uvm.internal.absoluteSource(positional{1}, pwd);
    end
    junit = '';
    if ~isempty(opts.junit)
        junit = fullfile(pwd, opts.junit);
        if startsWith(opts.junit, {'/', '\'}) || ~isempty(regexp(opts.junit, '^[A-Za-z]:', 'once'))
            junit = opts.junit;
        end
    end
    results = uvm.internal.runTests(project, target, junit);
end

function cmdActivate(args, quiet)
    [~, positional] = uvm.internal.parseArgs(args, {}, {});
    folder = pwd;
    if ~isempty(positional)
        folder = positional{1};
    end
    root = uvm.internal.findRoot(folder);
    if isempty(root)
        if quiet
            return
        end
        error('uvm:noProject', 'No uvm.json found in "%s" or its parents.', folder);
    end
    uvm.internal.activate(root);
end

function result = cmdRegistry(args, returnOnly)
    if isempty(args)
        args = {'list'};
    end
    cfg = uvm.internal.config();
    result = cfg.registries;
    switch args{1}
        case 'add'
            if numel(args) ~= 3
                error('uvm:badArgs', 'Usage: uvm registry add NAME URL');
            end
            url = uvm.internal.absoluteSource(args{3}, pwd);
            idx = find(strcmp({cfg.registries.name}, args{2}), 1);
            if isempty(idx)
                idx = numel(cfg.registries) + 1;
            end
            cfg.registries(idx, 1).name = args{2};
            cfg.registries(idx, 1).url = url;
            uvm.internal.config(cfg);
            uvm.internal.say('Registry "%s" -> %s', args{2}, url);
        case 'remove'
            if numel(args) ~= 2
                error('uvm:badArgs', 'Usage: uvm registry remove NAME');
            end
            keep = ~strcmp({cfg.registries.name}, args{2});
            if all(keep)
                error('uvm:noRegistry', 'No registry named "%s".', args{2});
            end
            cfg.registries = cfg.registries(keep);
            uvm.internal.config(cfg);
            uvm.internal.say('Removed registry "%s"', args{2});
        case 'list'
            if returnOnly
                return
            end
            if isempty(cfg.registries)
                fprintf('No registries configured. Add one with "uvm registry add NAME URL".\n');
            end
            for r = cfg.registries(:)'
                fprintf('%-12s %s\n', r.name, r.url);
            end
        otherwise
            error('uvm:badArgs', 'Usage: uvm registry add|remove|list');
    end
    result = cfg.registries;
end

function result = cmdCache(args, returnOnly)
    folder = uvm.internal.home();
    result = folder;
    if isempty(args)
        args = {'dir'};
    end
    switch args{1}
        case 'dir'
            if ~returnOnly
                fprintf('%s\n', folder);
            end
        case 'clean'
            uvm.internal.deactivate(false);
            for sub = {'git', 'pkgs'}
                target = fullfile(folder, sub{1});
                if isfolder(target)
                    rmdir(target, 's');
                end
            end
            uvm.internal.say('Cleaned %s', folder);
        case 'prune'
            opts = uvm.internal.parseArgs(args(2:end), {'--dry-run'}, {});
            removed = uvm.internal.cachePrune(opts.dry_run);
            result = removed;
            if returnOnly
                return
            end
            if isempty(removed)
                uvm.internal.say('Nothing to prune: every cached package is used by a project.');
                return
            end
            total = sum([removed.bytes]) / 2^20;
            if opts.dry_run
                fprintf('Would remove:\n');
                fprintf('  %s\n', removed.folder);
                fprintf('%d folder(s), %.1f MB. Run "uvm cache prune" to remove them.\n', numel(removed), total);
            else
                uvm.internal.say('Removed %d unused folder(s), freed %.1f MB', numel(removed), total);
            end
        otherwise
            error('uvm:badArgs', 'Usage: uvm cache dir|clean|prune [--dry-run]');
    end
end

function info = cmdSelf(args, returnOnly)
    [~, positional] = uvm.internal.parseArgs(args, {}, {});
    if isempty(positional)
        positional = {'version'};
    end
    root = fileparts(fileparts(mfilename('fullpath')));
    info = selfInfo(root);
    switch positional{1}
        case 'version'
            if returnOnly
                return
            end
            fprintf('uvm %s\n', describeSelf(info));
            fprintf('installed in %s\n', info.folder);
            if ~isempty(info.source)
                fprintf('source %s\n', info.source);
            end
            if ~info.managed
                fprintf('(a development copy: update it with git, not with uvm self update)\n');
            end
        case 'update'
            requireManaged(info);
            if numel(positional) > 1
                ref = positional{2};
            else
                ref = newestRelease(info.source);
            end
            runInstaller(root, 'Folder', root, 'Source', info.source, 'Ref', ref, 'Startup', false, ...
                'StartupFile', info.startupFile);
            after = selfInfo(root);
            if strcmp(after.commit, info.commit)
                uvm.internal.say('uvm is up to date (%s)', describeSelf(after));
            else
                uvm.internal.say('Updated uvm %s -> %s', describeSelf(info), describeSelf(after));
            end
            info = after;
        case 'uninstall'
            requireManaged(info);
            % Remove the hook from the startup.m the installer wrote it to, and no other.
            runInstaller(root, 'Folder', root, 'Uninstall', true, 'StartupFile', info.startupFile);
        otherwise
            error('uvm:badArgs', 'Usage: uvm self version | update [REF] | uninstall');
    end
end

function info = selfInfo(root)
%SELFINFO  Where uvm runs from, which commit, and whether install_uvm manages it.
    info = struct('version', uvm.internal.toolVersion(), 'folder', root, 'commit', '', ...
        'tag', '', 'source', '', 'managed', false, 'startupFile', '');
    [out, status] = uvm.internal.git('-C', root, 'rev-parse', '--short=8', 'HEAD');
    if status == 0
        info.commit = strtrim(out);
        [out, status] = uvm.internal.git('-C', root, 'describe', '--tags', '--exact-match');
        if status == 0
            info.tag = strtrim(out);
        end
        [out, status] = uvm.internal.git('-C', root, 'remote', 'get-url', 'origin');
        if status == 0
            info.source = strtrim(out);
        end
    end
    % install_uvm leaves a marker in .git; older installs are recognized by their location.
    marker = fullfile(root, '.git', 'uvm-install');
    info.managed = isfile(marker) || strcmp(root, fullfile(uvm.internal.home(), 'uvm'));
    if isfile(marker)
        startup = regexp(fileread(marker), '(?m)^startup: (.+)$', 'tokens', 'once');
        if ~isempty(startup)
            info.startupFile = strtrim(startup{1});
        end
    end
end

function text = describeSelf(info)
    text = info.version;
    if ~isempty(info.tag)
        text = sprintf('%s (%s)', text, info.tag);
    elseif ~isempty(info.commit)
        text = sprintf('%s (commit %s)', text, info.commit);
    end
end

function requireManaged(info)
    if ~info.managed
        error('uvm:selfNotInstalled', ['uvm in %s was not installed with install_uvm; it looks like a ' ...
            'development copy, so uvm will not change it. Update it with git there, or run install_uvm ' ...
            'for a managed installation.'], info.folder);
    end
    if isempty(info.source)
        error('uvm:selfNotInstalled', 'uvm in %s has no git origin to update from. Run install_uvm again.', info.folder);
    end
end

function ref = newestRelease(source)
%NEWESTRELEASE  Highest version tag of uvm's repository, or main if it has none.
    ref = 'main';
    [out, status] = uvm.internal.git('ls-remote', '--tags', '--refs', source);
    if status ~= 0
        return
    end
    names = regexprep(splitlines(strtrim(out)), '^.*refs/tags/', '');
    best = [];
    for i = 1:numel(names)
        v = uvm.internal.versionParse(names{i});
        if ~isempty(v) && (isempty(best) || uvm.internal.versionCompare(v, best) > 0)
            best = v;
            ref = names{i};
        end
    end
end

function runInstaller(root, varargin)
%RUNINSTALLER  Run the install_uvm.m that ships with this uvm installation.
%   It runs from a temporary copy at the top of the path, so another
%   install_uvm.m on the path cannot shadow it, and the installation may
%   replace or delete its own files while the installer runs.
    installer = fullfile(root, 'install_uvm.m');
    if ~isfile(installer)
        error('uvm:selfNotInstalled', 'No install_uvm.m in %s. Run install_uvm again.', root);
    end
    scratch = tempname;
    mkdir(scratch);
    copyfile(installer, scratch);
    addpath(scratch);
    cleanup = onCleanup(@() removeScratch(scratch));
    feval('install_uvm', varargin{:});
end

function removeScratch(folder)
    if contains([pathsep path pathsep], [pathsep folder pathsep])
        rmpath(folder);
    end
    clear install_uvm
    rmdir(folder, 's');
end

function cmdDoc(args)
    page = 'index';
    if ~isempty(args)
        page = regexprep(args{1}, '\.html$', '');
    end
    file = fullfile(fileparts(mfilename('fullpath')), 'doc', [page '.html']);
    if ~isfile(file)
        error('uvm:noDocPage', 'No documentation page "%s". Run "uvm doc" for the contents.', page);
    end
    web(file);
end

function project = setDependency(project, name, spec)
    raw = project.raw;
    deps = uvm.internal.fieldOr(raw, 'dependencies', struct());
    if isempty(deps)
        deps = struct();
    end
    deps.(name) = spec;
    raw.dependencies = deps;
    uvm.internal.writeManifest(project.manifestFile, raw);
    project = uvm.internal.loadProject(project.root);
end

function tf = isGitSource(target)
    tf = contains(target, '://') || isfolder(target) || endsWith(target, '.git') || ...
        ~isempty(regexp(target, '^[\w.-]+@[\w.-]+:', 'once'));
end

function name = nameFromUrl(url)
    url = regexprep(url, '[\\/]+$', '');
    url = regexprep(url, '\.git$', '');
    parts = regexp(url, '[\\/:]', 'split');
    name = matlab.lang.makeValidName(parts{end});
end

function printTable(headers, rows, links)
%PRINTTABLE  Columns as wide as their longest entry, with a bold header.
%   LINKS (optional) holds a command per row for its first cell ('' for none).
    widths = max(cellfun(@numel, [headers; rows]), [], 1);
    pad = @(cells) strjoin(cellfun(@(c, w) [c, repmat(' ', 1, w - numel(c))], ...
        cells, num2cell(widths), 'UniformOutput', false), '  ');
    fprintf('%s\n', uvm.internal.style('bold', deblank(pad(headers))));
    for i = 1:size(rows, 1)
        line = pad(rows(i, :));
        if nargin > 2 && ~isempty(links{i})
            % Padding is counted on the plain text, so the link markup cannot shift columns.
            line = [uvm.internal.style('link', rows{i, 1}, links{i}), line(numel(rows{i, 1}) + 1:end)];
        end
        fprintf('%s\n', deblank(line));
    end
end

function name = folderPackageName(folder)
%FOLDERPACKAGENAME  The name a local folder declares in its uvm.json, else its folder name.
    name = '';
    file = fullfile(folder, 'uvm.json');
    if isfile(file)
        try
            name = char(uvm.internal.fieldOr(uvm.internal.readJson(file), 'name', ''));
        catch
            name = '';
        end
    end
    if ~isvarname(name)
        name = nameFromUrl(folder);
    end
end

function rel = relativePath(target, base)
%RELATIVEPATH  TARGET relative to BASE with '/' separators, so the project
%   works wherever it and the folder are checked out side by side.
    t = strsplit(strrep(target, '\', '/'), '/');
    b = strsplit(strrep(base, '\', '/'), '/');
    if ~strcmpi(t{1}, b{1})
        rel = target;   % another drive
        return
    end
    n = 0;
    while n < min(numel(t), numel(b)) && strcmp(t{n + 1}, b{n + 1})
        n = n + 1;
    end
    rel = strjoin([repmat({'..'}, 1, numel(b) - n), t(n + 1:end)], '/');
    if isempty(rel)
        rel = '.';
    end
end

function restoreFile(file, text)
    if isempty(text)
        if isfile(file)
            delete(file);
        end
        return
    end
    fid = fopen(file, 'w', 'n', 'UTF-8');
    fwrite(fid, text, 'char');
    fclose(fid);
end
