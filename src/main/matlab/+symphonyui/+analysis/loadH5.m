function data = loadH5(path, varargin)
%LOADH5 Load a Symphony experiment .h5 file using pure MATLAB HDF5.
%
%   data = symphonyui.analysis.loadH5(path) returns a nested struct that
%   mirrors the HDF5 tree of the Symphony experiment file at `path`. Group
%   attributes become struct fields alongside child groups and datasets, so
%   the returned value can be explored with the MATLAB workspace browser.
%
%   Name-value options:
%       'LoadData' (default true)   - When false, response/stimulus sample
%           arrays are skipped (their metadata is preserved). Useful for
%           quickly inspecting large files.
%       'MaxDatasetBytes' (default Inf) - Skip datasets whose on-disk size
%           exceeds this value. Skipped datasets are replaced with a struct
%           that records the dataset's size and dtype.
%
%   The returned struct preserves Symphony's hierarchy:
%
%       data.experiment
%           .attributes         % struct of group attributes (uuid, purpose, ...)
%           .properties         % containers.Map of user-added properties
%           .keywords           % cellstr
%           .notes              % struct array with fields time, text
%           .devices            % struct array, one per device
%           .sources            % nested struct array of source entities
%           .epochGroups        % nested struct array of epoch groups
%
%   Each epochGroup contains .epochBlocks, each block contains .epochs,
%   each epoch contains .responses / .stimuli / .backgrounds keyed by
%   device name.
%
%   This function does NOT require the Symphony.Core .NET assemblies and
%   works on macOS, Linux, and Windows.
%
%   Example:
%       data = symphonyui.analysis.loadH5('recording_2024_01_15.h5');
%       epochs = data.experiment.epochGroups(1).epochBlocks(1).epochs;
%       response = epochs(1).responses.Amp1.data;
%       plot(response);

    p = inputParser();
    p.addRequired('path', @(x)ischar(x) || isstring(x));
    p.addParameter('LoadData', true, @(x)islogical(x) || isnumeric(x));
    p.addParameter('MaxDatasetBytes', Inf, @(x)isnumeric(x) && isscalar(x));
    p.parse(path, varargin{:});
    opts = p.Results;
    opts.path = char(opts.path);

    if ~exist(opts.path, 'file')
        error('symphonyui:analysis:loadH5:FileNotFound', ...
            'File does not exist: %s', opts.path);
    end

    info = h5info(opts.path);

    tree = readGroup(opts.path, info, opts);

    data = struct();
    data.sourceFile = opts.path;
    data.experiment = findExperiment(tree);
    data.raw = tree;
end

function node = readGroup(path, groupInfo, opts)
    node = struct();
    node.name = localName(groupInfo.Name);
    node.path = groupInfo.Name;
    node.attributes = readAttributes(groupInfo.Attributes);

    % Datasets attached directly to this group.
    if ~isempty(groupInfo.Datasets)
        for i = 1:numel(groupInfo.Datasets)
            ds = groupInfo.Datasets(i);
            fieldName = matlab.lang.makeValidName(ds.Name);
            node.(fieldName) = readDataset(path, groupInfo.Name, ds, opts);
        end
    end

    % Recurse into child groups. Keep them as a struct array when names
    % collide (they generally don't), otherwise expose by local name.
    if ~isempty(groupInfo.Groups)
        children = arrayfun(@(g)readGroup(path, g, opts), groupInfo.Groups);
        node = attachChildren(node, children);
    end

    % Convenience accessors for common Symphony entity containers.
    node = liftEntityContainer(node, 'sources');
    node = liftEntityContainer(node, 'epochGroups');
    node = liftEntityContainer(node, 'epochBlocks');
    node = liftEntityContainer(node, 'epochs');
    node = liftEntityContainer(node, 'devices');
    node = liftEntityContainer(node, 'responses');
    node = liftEntityContainer(node, 'stimuli');
    node = liftEntityContainer(node, 'backgrounds');
    node = liftNotes(node);
    node = liftProperties(node);
    node = liftKeywords(node);
end

function dataOut = readDataset(path, groupPath, dsInfo, opts)
    fullPath = [groupPath '/' dsInfo.Name];
    if strcmp(groupPath, '/')
        fullPath = ['/' dsInfo.Name];
    end

    sz = dsInfo.Dataspace.Size;
    if isempty(sz)
        sz = 1;
    end
    numBytes = prod(double(sz));
    if isfield(dsInfo, 'Datatype') && isfield(dsInfo.Datatype, 'Size')
        numBytes = numBytes * double(dsInfo.Datatype.Size);
    end

    skip = ~opts.LoadData && looksLikeSampleData(dsInfo.Name);
    skip = skip || (numBytes > opts.MaxDatasetBytes);

    if skip
        dataOut = struct( ...
            'skipped', true, ...
            'size', dsInfo.Dataspace.Size, ...
            'datatype', dsInfo.Datatype, ...
            'path', fullPath);
        return;
    end

    try
        raw = h5read(path, fullPath);
    catch x
        dataOut = struct('error', x.message, 'path', fullPath);
        return;
    end

    dataOut = struct();
    dataOut.data = unpackCompound(raw);
    dataOut.attributes = readAttributes(dsInfo.Attributes);
    dataOut.path = fullPath;
end

function attrs = readAttributes(attrInfo)
    attrs = struct();
    if isempty(attrInfo)
        return;
    end
    for i = 1:numel(attrInfo)
        a = attrInfo(i);
        name = matlab.lang.makeValidName(a.Name);
        value = a.Value;
        if iscell(value) && isscalar(value)
            value = value{1};
        end
        if isa(value, 'uint8') && ~isempty(value) && all(value < 128)
            % Null-terminated C strings come back as uint8; keep the original too.
        end
        attrs.(name) = value;
    end
end

function name = localName(fullPath)
    parts = regexp(fullPath, '/', 'split');
    parts = parts(~cellfun(@isempty, parts));
    if isempty(parts)
        name = '/';
    else
        name = parts{end};
    end
end

function out = unpackCompound(raw)
    out = raw;
    if isstruct(raw)
        fields = fieldnames(raw);
        for i = 1:numel(fields)
            raw.(fields{i}) = unpackCompound(raw.(fields{i}));
        end
        out = raw;
        return;
    end
    if iscell(raw)
        try
            converted = cellfun(@castToChar, raw, 'UniformOutput', false);
            if all(cellfun(@ischar, converted))
                out = converted;
            end
        catch
            % leave out = raw
        end
    end
end

function s = castToChar(v)
    if ischar(v) || isstring(v)
        s = char(v);
    elseif isnumeric(v) && ~isempty(v) && all(v >= 0 & v < 256)
        s = char(v(:)');
    else
        s = v;
    end
end

function parent = attachChildren(parent, children)
    if isempty(children)
        return;
    end
    names = {children.name};
    validNames = cellfun(@matlab.lang.makeValidName, names, 'UniformOutput', false);
    [uniqueNames, ~, idx] = unique(validNames, 'stable');
    for k = 1:numel(uniqueNames)
        group = children(idx == k);
        fieldName = uniqueNames{k};
        if isscalar(group)
            parent.(fieldName) = group;
        else
            parent.(fieldName) = group;
        end
    end
end

function node = liftEntityContainer(node, name)
    if ~isfield(node, name)
        return;
    end
    container = node.(name);
    if ~isstruct(container) || ~isscalar(container)
        return;
    end
    % A Symphony entity container group holds child groups keyed by UUID or
    % device name; flatten to a struct array.
    fields = fieldnames(container);
    skip = {'name', 'path', 'attributes'};
    kids = struct([]);
    for i = 1:numel(fields)
        f = fields{i};
        if ismember(f, skip)
            continue;
        end
        child = container.(f);
        if ~isstruct(child)
            continue;
        end
        for j = 1:numel(child)
            if isempty(kids)
                kids = child(j);
            else
                kids(end+1) = alignStruct(kids(1), child(j)); %#ok<AGROW>
            end
        end
    end
    if ~isempty(kids)
        node.(name) = kids;
    end
end

function node = liftNotes(node)
    if ~isfield(node, 'notes')
        return;
    end
    notes = node.notes;
    if isstruct(notes) && isfield(notes, 'data')
        raw = notes.data;
        if isstruct(raw)
            fields = fieldnames(raw);
            timeField = pickField(fields, {'time', 'Time', 'ticks'});
            textField = pickField(fields, {'text', 'Text'});
            if ~isempty(timeField) && ~isempty(textField)
                n = numel(raw.(textField));
                out = repmat(struct('time', [], 'text', ''), n, 1);
                for i = 1:n
                    t = raw.(timeField);
                    if isstruct(t) && isfield(t, 'ticks')
                        out(i).time = ticksToDatetime(t.ticks(i));
                    elseif isnumeric(t)
                        out(i).time = ticksToDatetime(t(i));
                    else
                        out(i).time = t;
                    end
                    txt = raw.(textField);
                    if iscell(txt)
                        out(i).text = char(txt{i});
                    else
                        out(i).text = char(txt);
                    end
                end
                node.notes = out;
            end
        end
    end
end

function node = liftProperties(node)
    if ~isfield(node, 'properties')
        return;
    end
    props = node.properties;
    if ~isstruct(props)
        return;
    end
    m = containers.Map();
    if isfield(props, 'attributes') && isstruct(props.attributes)
        attrs = props.attributes;
        fields = fieldnames(attrs);
        for i = 1:numel(fields)
            m(fields{i}) = attrs.(fields{i});
        end
    end
    node.properties = m;
end

function node = liftKeywords(node)
    if ~isfield(node, 'keywords')
        return;
    end
    kw = node.keywords;
    if isstruct(kw) && isfield(kw, 'data')
        raw = kw.data;
        if iscell(raw)
            node.keywords = cellfun(@castToChar, raw, 'UniformOutput', false);
        elseif ischar(raw)
            node.keywords = {raw};
        end
    end
end

function f = pickField(fields, candidates)
    f = '';
    for i = 1:numel(candidates)
        hit = find(strcmpi(fields, candidates{i}), 1, 'first');
        if ~isempty(hit)
            f = fields{hit};
            return;
        end
    end
end

function dt = ticksToDatetime(ticks)
    % .NET DateTime ticks: 100-nanosecond intervals since 0001-01-01 UTC.
    try
        ticks = double(ticks);
        secondsFromEpoch = ticks / 1e7 - 62135596800;
        dt = datetime(secondsFromEpoch, 'ConvertFrom', 'posixtime', 'TimeZone', 'UTC');
    catch
        dt = ticks;
    end
end

function b = looksLikeSampleData(name)
    b = any(strcmpi(name, {'data', 'samples', 'signal'}));
end

function exp = findExperiment(tree)
    % The root group of a Symphony H5 file contains exactly one experiment
    % group (named after the experiment's UUID). Return it if we can spot
    % it, otherwise fall back to the whole tree.
    exp = tree;
    fields = fieldnames(tree);
    for i = 1:numel(fields)
        candidate = tree.(fields{i});
        if isstruct(candidate) && isscalar(candidate) && ...
                (isfield(candidate, 'sources') || isfield(candidate, 'epochGroups'))
            exp = candidate;
            return;
        end
    end
end

function a = alignStruct(template, a)
    tFields = fieldnames(template);
    aFields = fieldnames(a);
    missing = setdiff(tFields, aFields);
    for i = 1:numel(missing)
        a.(missing{i}) = [];
    end
    extra = setdiff(aFields, tFields);
    for i = 1:numel(extra)
        a = rmfield(a, extra{i});
    end
    a = orderfields(a, template);
end
