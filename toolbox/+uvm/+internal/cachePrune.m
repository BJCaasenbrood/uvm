function removed = cachePrune(dryRun)
%CACHEPRUNE  Delete cached packages and repositories that no known project uses.
%   REMOVED = uvm.internal.cachePrune(DRYRUN) returns a struct array (fields
%   folder and bytes) of what was, or with DRYRUN would be, deleted. In use are: every package in the
%   uvm.lock of a project synced on this machine (see
%   uvm.internal.knownProjects), the git mirrors those packages come from,
%   and the mirrors of configured registries. Unfinished downloads
%   (*.partial-*) are always removed.

    home = uvm.internal.home();
    keepPackages = {};
    keepMirrors = {};
    registries = uvm.internal.config().registries;
    for root = uvm.internal.knownProjects('list')
        try
            project = uvm.internal.loadProject(root{1});
        catch
            continue
        end
        registries = [registries; project.manifest.registries]; %#ok<AGROW>
        lock = uvm.internal.readLock(project.lockFile);
        if isempty(lock)
            continue
        end
        for p = lock.packages(:)'
            if strcmp(p.kind, 'path')
                continue
            end
            keepPackages{end + 1} = uvm.internal.packageDir(p, project.root); %#ok<AGROW>
            keepMirrors{end + 1} = uvm.internal.mirrorDir(p.source); %#ok<AGROW>
        end
    end
    for r = registries(:)'
        keepMirrors{end + 1} = uvm.internal.mirrorDir(r.url); %#ok<AGROW>
    end

    unused = {};
    for folder = subfolders(fullfile(home, 'pkgs'))
        for version = subfolders(folder{1})
            if contains(version{1}, '.partial-') || ~any(strcmp(version{1}, keepPackages))
                unused{end + 1} = version{1}; %#ok<AGROW>
            end
        end
    end
    for mirror = subfolders(fullfile(home, 'git'))
        if contains(mirror{1}, '.partial-') || ~any(strcmp(mirror{1}, keepMirrors))
            unused{end + 1} = mirror{1}; %#ok<AGROW>
        end
    end
    removed = struct('folder', unused, 'bytes', cellfun(@folderBytes, unused, 'UniformOutput', false));

    if dryRun
        return
    end
    for i = 1:numel(removed)
        rmdir(removed(i).folder, 's');
    end
    % Drop package folders that no longer hold any version.
    for folder = subfolders(fullfile(home, 'pkgs'))
        if isempty(subfolders(folder{1}))
            rmdir(folder{1});
        end
    end
end

function bytes = folderBytes(folder)
    listing = dir(fullfile(folder, '**', '*'));
    bytes = sum([listing(~[listing.isdir]).bytes]);
end

function folders = subfolders(parent)
    folders = {};
    if ~isfolder(parent)
        return
    end
    listing = dir(parent);
    listing = listing([listing.isdir] & ~ismember({listing.name}, {'.', '..'}));
    if isempty(listing)
        return
    end
    folders = fullfile(parent, {listing.name});
    folders = reshape(folders, 1, []);
end
