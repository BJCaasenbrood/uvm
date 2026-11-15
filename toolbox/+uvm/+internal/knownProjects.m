function roots = knownProjects(action, root)
%KNOWNPROJECTS  Projects synced on this machine, so "uvm cache prune" knows what is in use.
%   uvm.internal.knownProjects('add', ROOT) records a project.
%   ROOTS = uvm.internal.knownProjects('list') returns the recorded projects
%   that still have a uvm.json, and forgets the others.
%
%   The list lives in UVM_HOME/projects.json. Losing it is harmless: a
%   project that is not listed only has to download its packages again.

    file = fullfile(uvm.internal.home(), 'projects.json');
    roots = {};
    if isfile(file)
        try
            roots = uvm.internal.toCellstr(uvm.internal.fieldOr(uvm.internal.readJson(file), 'projects', {}));
        catch
            roots = {};
        end
    end
    switch action
        case 'add'
            if any(strcmp(roots, root))
                return
            end
            roots{end + 1} = root;
        case 'list'
            alive = cellfun(@(r) isfile(fullfile(r, 'uvm.json')), roots);
            if all(alive)
                return
            end
            roots = roots(alive);
    end
    folder = fileparts(file);
    if ~isfolder(folder)
        mkdir(folder);
    end
    uvm.internal.writeJson(file, struct('projects', {roots}));
end
