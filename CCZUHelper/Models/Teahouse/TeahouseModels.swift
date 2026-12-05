//
//  TeahouseModels.swift
//  CCZUHelper
//
//  Created by rayanceking on 2025/12/14.
//  根据 Supabase 数据库类型定义生成的模型

import Foundation
import Combine

// MARK: - Enums

/// 帖子状态枚举（对应数据库 post_status enum）
nonisolated enum PostStatus: String, Codable, CaseIterable {
    case available
    case sold
    case pending
    case archived
}

// MARK: - Database Tables

/// 用户资料（对应 profiles 表）
nonisolated struct Profile: Codable, Identifiable {
    let id: String
    let realName: String
    let studentId: String
    let className: String
    let collegeName: String
    let grade: Int
    let username: String
    let avatarUrl: String?
    let isPrivilege: Bool?
    let createdAt: Date
    
    enum CodingKeys: String, CodingKey {
        case id
        case realName = "real_name"
        case studentId = "student_id"
        case className = "class_name"
        case collegeName = "college_name"
        case grade
        case username
        case avatarUrl = "avatar_url"
        case isPrivilege = "is_privilege"
        case createdAt = "created_at"
    }
}

/// 分类（对应 categories 表）
nonisolated struct Category: Codable, Identifiable {
    let id: Int
    let name: String
}

/// 帖子（对应 posts 表）
nonisolated struct TeahousePostDTO: Codable, Identifiable {
    let id: String
    let userId: String
    let categoryId: Int
    let title: String
    let content: String
    /// 注意：数据库中 image_urls 是 string 类型，可能是 JSON 字符串
    let imageUrls: String?
    let price: Double?
    let isAnonymous: Bool?
    let status: PostStatus
    let createdAt: Date
    
    enum CodingKeys: String, CodingKey {
        case id
        case userId = "user_id"
        case categoryId = "category_id"
        case title
        case content
        case imageUrls = "image_urls"
        case price
        case isAnonymous = "is_anonymous"
        case status
        case createdAt = "created_at"
    }
    
    /// 解析 image_urls 为数组
    var imageUrlsArray: [String] {
        guard let imageUrls = imageUrls,
              !imageUrls.isEmpty else { return [] }
        
        // 尝试作为 JSON 数组解析
        if let data = imageUrls.data(using: .utf8),
           let urls = try? JSONDecoder().decode([String].self, from: data) {
            return urls
        }
        
        // 如果是单个 URL，返回包含单个元素的数组
        return [imageUrls]
    }
}

/// 评论（对应 comments 表）
nonisolated struct Comment: Codable, Identifiable {
    let id: String
    let postId: String?
    let userId: String?
    let parentCommentId: String?
    let content: String
    let photoUrl: String?
    let isAnonymous: Bool?
    let createdAt: Date?
    
    enum CodingKeys: String, CodingKey {
        case id
        case postId = "post_id"
        case userId = "user_id"
        case parentCommentId = "parent_comment_id"
        case content
        case photoUrl = "photo_url"
        case isAnonymous = "is_anonymous"
        case createdAt = "created_at"
    }
}

/// 点赞（对应 likes 表）
/// 注意：数据库中没有 created_at 字段
nonisolated struct Like: Codable, Identifiable {
    let id: String
    let userId: String
    let postId: String?
    let commentId: String?
    
    enum CodingKeys: String, CodingKey {
        case id
        case userId = "user_id"
        case postId = "post_id"
        case commentId = "comment_id"
    }
}

/// 横幅（对应 banners 表）
nonisolated struct Banner: Codable, Identifiable {
    let id: String
    let title: String
    let content: String?
    let color: String?
    let startDate: Date?
    let endDate: Date?
    let isActive: Bool?
    let createdAt: Date?
    
    enum CodingKeys: String, CodingKey {
        case id
        case title
        case content
        case color
        case startDate = "start_date"
        case endDate = "end_date"
        case isActive = "is_active"
        case createdAt = "created_at"
    }
}

// MARK: - Database Views

/// 带元数据的帖子（对应 posts_with_metadata 视图）
nonisolated struct PostWithMetadata: Codable, Identifiable {
    let id: String?
    let userId: String?
    let categoryId: Int?
    let title: String?
    let content: String?
    let imageUrls: String?
    let price: Double?
    let isAnonymous: Bool?
    let status: PostStatus?
    let createdAt: Date?
    /// 计算字段
    let likeCount: Int?
    let commentCount: Int?
    let rootCommentCount: Int?
    let reportCount: Int?
    
    enum CodingKeys: String, CodingKey {
        case id
        case userId = "user_id"
        case categoryId = "category_id"
        case title
        case content
        case imageUrls = "image_urls"
        case price
        case isAnonymous = "is_anonymous"
        case status
        case createdAt = "created_at"
        case likeCount = "like_count"
        case commentCount = "comment_count"
        case rootCommentCount = "root_comment_count"
        case reportCount = "report_count"
    }
    
    /// 解析 image_urls 为数组
    var imageUrlsArray: [String] {
        guard let imageUrls = imageUrls,
              !imageUrls.isEmpty else { return [] }
        
        if let data = imageUrls.data(using: .utf8),
           let urls = try? JSONDecoder().decode([String].self, from: data) {
            return urls
        }
        
        return [imageUrls]
    }
}

/// 活跃横幅（对应 active_banners 视图）
nonisolated struct ActiveBanner: Codable, Identifiable {
    let id: String?
    let title: String?
    let content: String?
    let color: String?
    let startDate: Date?
    let endDate: Date?
    let isActive: Bool?
    let createdAt: Date?
    
    enum CodingKeys: String, CodingKey {
        case id
        case title
        case content
        case color
        case startDate = "start_date"
        case endDate = "end_date"
        case isActive = "is_active"
        case createdAt = "created_at"
    }
}

// MARK: - Composite Models (for queries with joins)

/// 用户资料预览（只包含必要字段，从 WaterfallPost 中移出为顶级结构）
nonisolated struct WaterfallProfilePreview: Codable {
    let username: String
    let avatarUrl: String?
    let isPrivilege: Bool?
    
    enum CodingKeys: String, CodingKey {
        case username
        case avatarUrl = "avatar_url"
        case isPrivilege = "is_privilege"
    }
}

/// 评论用户资料预览（用于评论列表）
nonisolated struct CommentProfilePreview: Codable {
    let username: String
    let realName: String?
    let avatarUrl: String?
    let isPrivilege: Bool?
    
    enum CodingKeys: String, CodingKey {
        case username
        case realName = "real_name"
        case avatarUrl = "avatar_url"
        case isPrivilege = "is_privilege"
    }
}

/// 瀑布流帖子（包含用户信息）
nonisolated struct WaterfallPost: Codable, Identifiable {
    let post: PostWithMetadata
    let profile: WaterfallProfilePreview? // Now references the top-level struct
    
    var id: String? { post.id }
}

/// 评论详情（包含用户信息）
nonisolated struct CommentWithProfile: Codable, Identifiable {
    let comment: Comment
    let profile: CommentProfilePreview?
    
    var id: String { comment.id }
}

/// 举报信息
nonisolated struct Report: Codable, Identifiable {
    let id: String
    let postId: String
    let reason: String
    let createdAt: Date
    
    enum CodingKeys: String, CodingKey {
        case id
        case postId = "post_id"
        case reason
        case createdAt = "created_at"
    }
}

/// 被举报的帖子（包含举报信息）
nonisolated struct ReportedPost: Codable, Identifiable {
    let post: PostWithMetadata
    let profile: WaterfallProfilePreview?
    let reports: [Report]
    
    var id: String? { post.id }
}

/// 屏蔽的用户
nonisolated struct BlockedUserInfo: Identifiable, Hashable {
    let blockedUserId: String
    let username: String
    let avatarUrl: String?
    let blockedAt: Date?

    var id: String { blockedUserId }
}

/// 屏蔽的帖子
nonisolated struct BlockedPostInfo: Identifiable, Hashable {
    let postId: String
    let title: String
    let author: String
    let createdAt: Date?
    let blockedAt: Date?

    var id: String { postId }
}
