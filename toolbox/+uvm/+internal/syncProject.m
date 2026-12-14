function syncProject(project, upgrade, frozen, before)
%SYNCPROJECT  Lock if needed, install, check the environment and activate.
%   Prints what changed compared to BEFORE (default: the current uvm.lock).

    if nargin < 4
        before = uvm.internal.readLock(project.lockFile);
    end
    lock = uvm.internal.lockProject(project, upgrade, false, frozen);
    uvm.internal.install(project, lock);
    uvm.internal.printChanges(before, lock);
    uvm.internal.checkEnvironment(project, lock);
    uvm.internal.activate(project.root);
end
